// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/backfill_alert.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/group_members_collage.dart';
import 'package:fluffychat/utils/locked_notifications.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/conversation.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/notification_body.dart';
import 'package:fluffychat/utils/notification_media.dart';
import 'package:fluffychat/utils/notification_snooze.dart';
import 'package:fluffychat/utils/one_time_code.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/utils/windows_toast_identity.dart';
import 'package:fluffychat/utils/windows_toast_images.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';
import 'package:universal_html/html.dart' as html;

/// The buttons of a Windows toast for [event], whose [payload] they carry.
/// A message with a one-time code (see [oneTimeCodeOf]) offers to copy it
/// first, which also marks it read. Toasts take up to five buttons, so the
/// others stay.
List<WindowsAction> windowsNotificationActions(
  Event event,
  L10n l10n,
  String payload,
) {
  if (!{
    EventTypes.Message,
    EventTypes.Encrypted,
    EventTypes.Sticker,
  }.contains(event.type)) {
    return [];
  }
  final code = oneTimeCodeOf(event);
  return [
    if (code != null)
      WindowsAction(
        content: l10n.copyOneTimeCode(code),
        arguments: windowsNotificationActionArguments(
          FluffyChatNotificationActions.copyCode,
          payload,
          code: code,
        ),
      ),
    WindowsAction(
      content: l10n.reply,
      arguments: windowsNotificationActionArguments(
        FluffyChatNotificationActions.reply,
        payload,
      ),
      inputId: windowsReplyInputId,
    ),
    WindowsAction(
      content: l10n.markAsRead,
      arguments: windowsNotificationActionArguments(
        FluffyChatNotificationActions.markAsRead,
        payload,
      ),
    ),
  ];
}

/// The macOS details of the notification for [event] in the chat titled
/// [title]. A message posts as a communication notification (see
/// [DarwinNotificationCommunication]): [senderName] with [senderImage] in
/// place of the app icon and, outside a one-to-one chat, [title] as the
/// group's name (macOS has no way to give the group's picture). As the
/// system then names the sender itself, the notification shows [body], the
/// message without "[senderName]: "; the notification's own body stays for
/// when the system refuses. [picture], a local image file, is attached as
/// the notification's thumbnail; the system moves the file into its own
/// store when it takes it.
DarwinNotificationDetails macosNotificationDetails(
  Event event, {
  required String title,
  required String threadIdentifier,
  required String? categoryIdentifier,
  required int badgeNumber,
  required String senderName,
  String? body,
  Uri? senderImage,
  Uri? picture,
}) {
  final isMessage = {
    EventTypes.Message,
    EventTypes.Encrypted,
    EventTypes.Sticker,
  }.contains(event.type);
  final isGroup = !event.room.isOneToOne;
  return DarwinNotificationDetails(
    categoryIdentifier: categoryIdentifier,
    badgeNumber: badgeNumber,
    threadIdentifier: threadIdentifier,
    communication: isMessage
        ? DarwinNotificationCommunication(
            conversationIdentifier: threadIdentifier,
            senderIdentifier: event.senderId,
            senderName: senderName,
            senderImagePath: senderImage?.toFilePath(),
            groupName: isGroup ? title : null,
            body: body,
          )
        : null,
    attachments: isMessage && picture != null
        ? [
            DarwinNotificationAttachment(
              picture.toFilePath(),
              identifier: 'image',
            ),
          ]
        : null,
  );
}

extension LocalNotificationsExtension on MatrixState {
  static final html.AudioElement _audioPlayer = html.AudioElement()
    ..src = 'assets/assets/sounds/ui/new_message.wav'
    ..load();

  Future<void> showLocalNotification(Event event) async {
    if (notificationsSnoozedUntil != null) return;

    if (kIsWeb &&
        WebFlutterLocalNotificationsPlugin().permissionStatus != .granted) {
      return;
    }

    final l10n = L10n.of(context);
    final roomId = event.room.id;
    if (isChatActive(activeRoomId, event.room.client, roomId)) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        return;
      }
    }

    // History a bridge sends into a new room is not news; no toast for it.
    final backfill = backfillDetector.classify(
      roomId: roomId,
      eventTime: event.originServerTs,
      roomCreated: roomCreationTime(event.room),
      fromBridge: isBridgeGhostEvent(
        event,
        MatrixFeatures.forClient(event.room.client).bridgeOf(event.room),
      ),
    );
    if (backfill != null) {
      Logs().i('Notification: backfill (${backfill.name}), no toast.');
      return;
    }
    backfillDetector.noteNews(roomId);

    // A merged contact's rooms share one title and one notification.
    final conversation = notificationConversation(event.room.client, roomId);
    final title =
        notificationConversationName(
          event.room.client,
          roomId,
          MatrixLocals(L10n.of(context)),
        ) ??
        event.room.chatDisplayname(MatrixLocals(L10n.of(context)));
    final groupSender = event.room.isOneToOne
        ? null
        : await event.fetchSenderUser() ?? event.senderFromMemoryOrFallback;
    final body = notificationToastBody(
      event,
      l10n,
      sender: groupSender?.calcDisplayname(),
    );
    final avatarUrl = event.room.chatAvatar;

    const size = 128;
    const thumbnailMethod = ThumbnailMethod.crop;

    if (kIsWeb && avatarUrl != null) {
      // Pre-cache so that we can later just set the thumbnail uri as icon:
      try {
        await client.downloadMxcCached(
          avatarUrl,
          width: size,
          height: size,
          thumbnailMethod: thumbnailMethod,
          isThumbnail: true,
          rounded: true,
        );
      } catch (e, s) {
        Logs().d('Unable to pre-download avatar for web notification', e, s);
      }
    }

    final id =
        PlatformInfos.isMacOS || PlatformInfos.isIOS || PlatformInfos.isWeb
        ? '${client.clientName}_${roomId}_${event.eventId}'.hashCode
        : '${client.clientName}_$conversation'.hashCode;

    final unreadRooms = client.rooms.where((r) => r.isUnreadOrInvited).length;

    if (kIsWeb && AppSettings.webNotificationSound.value) _audioPlayer.play();

    final payload = FluffyChatPushPayload(
      client.clientName,
      event.room.id,
      event.eventId,
      // The Copy code button of a Mac notification (darwinCodeCategory)
      // takes its code from here.
      code: PlatformInfos.isMacOS ? oneTimeCodeOf(event) : null,
    ).toString();

    // Locked under the hardware key with content hidden: only "New message
    // in Seam", under the id the real notification takes once the app
    // unlocks (LockedNotifications.release), so it replaces this one.
    if (LockedNotifications.hidesContent) {
      LockedNotifications.hold(id, event);
      await FlutterLocalNotificationsPlugin().show(
        id: id,
        title: AppSettings.applicationName.value,
        body: l10n.newMessageInFluffyChat,
        payload: payload,
      );
      return;
    }
    // The picture the chat list shows for the chat: a merged contact's is
    // the picture of the network last talked on that has one (see
    // person_photo.dart; the address book is only read on phones), a group
    // without one shows its members. Windows shows it on the toast, macOS
    // as the sender's picture in a one-to-one chat; a Mac notification
    // cannot carry a group's picture.
    final showsPictures = PlatformInfos.isWindows || PlatformInfos.isMacOS;
    final showsChatPicture =
        PlatformInfos.isWindows ||
        PlatformInfos.isMacOS && event.room.isOneToOne;
    final avatarRoom =
        MergedContact.ofRoom(client, roomId)?.sendViaRoom ?? event.room;
    final chatCollage = showsChatPicture && GroupAvatar.shows(avatarRoom)
        ? await _collageFile(avatarRoom, size)
        : null;
    final chatAvatarUrl = networkPictureOfRoom(event.room);
    final chatAvatar = !showsChatPicture
        ? null
        : chatCollage ??
              (chatAvatarUrl != null
                  ? await _avatarFile(chatAvatarUrl, size, thumbnailMethod)
                  : null) ??
              await _fallbackAvatarFile(title, size);
    // In a group the sender's own picture stands for them on a Mac.
    final macosSenderName = groupSender?.calcDisplayname() ?? title;
    final macosSenderAvatarUrl = groupSender?.avatarUrl;
    final macosSenderImage = !PlatformInfos.isMacOS
        ? null
        : groupSender == null
        ? chatAvatar
        : (macosSenderAvatarUrl != null
                  ? await _avatarFile(
                      macosSenderAvatarUrl,
                      size,
                      thumbnailMethod,
                    )
                  : null) ??
              await _fallbackAvatarFile(macosSenderName, size);
    final isMessage = {
      EventTypes.Message,
      EventTypes.Encrypted,
      EventTypes.Sticker,
    }.contains(event.type);
    final darwinCategory = isMessage ? darwinMessageCategoryOf(event) : null;

    // A switch between light and dark mode shows in this toast's icon (the
    // packaged app's comes from its manifest; see refreshToastIcon).
    if (PlatformInfos.isWindows) await refreshToastIcon();

    // A photo or video shows with the text: under it on Windows, as the
    // thumbnail on macOS. Its download starts now; the notification waits a
    // moment for it and otherwise goes out as text, to be posted again with
    // the picture under the same id once it arrives.
    final mediaFuture = showsPictures
        ? notificationMediaFileOf(
            event,
            notificationId: id,
            directory: PlatformInfos.isWindows
                ? windowsNotificationMediaDirectory
                : macosNotificationMediaDirectory,
            timeout: _mediaTimeout,
          )
        : null;
    final media = await mediaFuture?.timeout(_mediaWait, onTimeout: () => null);

    Future<void> post(Uri? picture) async =>
        await FlutterLocalNotificationsPlugin().show(
          id: id,
          title: title,
          body: body,
          notificationDetails: NotificationDetails(
            linux: LinuxNotificationDetails(
              sound: ThemeLinuxSound('message-new-instant'),
              actions: switch (event.type) {
                EventTypes.Message ||
                EventTypes.Encrypted ||
                EventTypes.Sticker => [
                  LinuxNotificationAction(
                    key: FluffyChatNotificationActions.markAsRead.name,
                    label: l10n.markAsRead,
                  ),
                  LinuxNotificationAction(
                    key: FluffyChatNotificationActions.mute.name,
                    label: l10n.mute,
                  ),
                ],
                _ => [],
              },
            ),
            windows: WindowsNotificationDetails(
              timestamp: event.originServerTs,
              images: [
                if (PlatformInfos.isWindows)
                  ...windowsToastImages(
                    avatar: chatAvatar ?? _windowsAppLogo,
                    title: title,
                    // The collage is round faces on a clear square already.
                    roundAvatar: chatAvatar != null && chatCollage == null,
                    media: picture,
                    mediaAltText: body,
                  ),
              ],
              inputs: [
                if (isMessage)
                  WindowsTextInput(
                    id: windowsReplyInputId,
                    placeHolderContent: l10n.writeAMessage,
                  ),
              ],
              actions: windowsNotificationActions(event, l10n, payload),
            ),
            macOS: macosNotificationDetails(
              event,
              title: title,
              threadIdentifier: '${client.clientName}_$conversation',
              categoryIdentifier: darwinCategory,
              badgeNumber: unreadRooms,
              senderName: macosSenderName,
              body: notificationBodyOf(event, l10n),
              senderImage: macosSenderImage,
              picture: picture,
            ),
            web: WebNotificationDetails(
              renotify: true,
              iconUrl: kIsWeb
                  ? await avatarUrl?.getThumbnailUri(
                      client,
                      width: size,
                      height: size,
                      method: thumbnailMethod,
                    )
                  : null,
              timestamp: event.originServerTs,
            ),
          ),
          payload: payload,
        );

    await post(media);
    await _dropMacosPicture(media);
    if (media == null && mediaFuture != null) {
      // Too slow for the notification: it is posted again with the picture.
      final arrived = await mediaFuture;
      if (arrived != null) {
        await post(arrived);
        await _dropMacosPicture(arrived);
      }
    }
  }

  /// How long a notification waits for its picture before going out as
  /// text.
  static const _mediaWait = Duration(seconds: 2);

  /// How long the picture of a notification may take at most.
  static const _mediaTimeout = Duration(seconds: 15);

  /// Deletes the picture file of a Mac notification once it is posted. The
  /// system moves an attachment into its own store as it takes the
  /// notification, so this finds nothing unless the attachment was refused;
  /// either way no decrypted picture stays in the app's folder.
  static Future<void> _dropMacosPicture(Uri? picture) async {
    if (picture == null || !PlatformInfos.isMacOS) return;
    try {
      final file = File.fromUri(picture);
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e) {
      Logs().d('Unable to delete a notification picture', e);
    }
  }

  /// Draws the same fallback avatar the app shows for a chat without one:
  /// initials, or an icon for number-named chats, in the name's colours.
  Future<Uri?> _fallbackAvatarFile(String name, int size) async {
    try {
      final letters = Avatar.calcFallbackLetters(name);
      final icon = Avatar.numberIcon(name);
      final colors = letters.avatarColors;
      final key =
          '$letters ${icon?.codePoint} '
                  '${colors.fill.toARGB32()}'
              .hashCode
              .toUnsigned(32);
      final file = File(
        '${(await getTemporaryDirectory()).path}'
        '${Platform.pathSeparator}notification_avatars'
        '${Platform.pathSeparator}fallback_$key.png',
      );
      if (file.existsSync()) return file.uri;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
        Paint()..color = colors.fill,
      );
      // Same text styles as the Avatar widget, scaled to the image size.
      final painter = TextPainter(
        textDirection: TextDirection.ltr,
        text: icon != null
            ? TextSpan(
                text: String.fromCharCode(icon.codePoint),
                style: TextStyle(
                  fontFamily: icon.fontFamily,
                  package: icon.fontPackage,
                  fontSize: size / 2,
                  color: colors.onFill,
                ),
              )
            : TextSpan(
                text: letters,
                style: TextStyle(
                  // Painted outside the widget tree, so the app font is named.
                  fontFamily: 'GoogleSansFlex',
                  fontWeight: FontWeight.bold,
                  fontSize: size / 2.5,
                  color: colors.onFill,
                ),
              ),
      )..layout();
      painter.paint(
        canvas,
        Offset((size - painter.width) / 2, (size - painter.height) / 2),
      );
      painter.dispose();
      final image = await recorder.endRecording().toImage(size, size);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (png == null) return null;
      await file.create(recursive: true);
      await file.writeAsBytes(png.buffer.asUint8List());
      return file.uri;
    } catch (e, s) {
      Logs().w('Unable to draw a fallback avatar for a notification', e, s);
      return null;
    }
  }

  /// The members' collage of a group without a picture, cached as a file
  /// for the toast like the other avatars.
  Future<Uri?> _collageFile(Room room, int size) async {
    try {
      final bytes = await groupMembersCollage(client, room, size: size);
      if (bytes == null) return null;
      final file = File(
        '${(await getTemporaryDirectory()).path}'
        '${Platform.pathSeparator}notification_avatars'
        '${Platform.pathSeparator}collage_'
        '${sha256.convert(bytes).toString().substring(0, 16)}.png',
      );
      if (!file.existsSync()) {
        await file.create(recursive: true);
        await file.writeAsBytes(bytes);
      }
      return file.uri;
    } catch (e, s) {
      Logs().w('Unable to draw a group avatar for a notification', e, s);
      return null;
    }
  }

  /// Shown if neither the chat's avatar nor a drawn fallback is available.
  static Uri get _windowsAppLogo => Uri.file(windowsToastIcon());

  /// Windows toasts of unpackaged apps and Mac notifications can only show
  /// local image files, so an avatar is cached as one under the temp
  /// directory.
  Future<Uri?> _avatarFile(
    Uri avatarUrl,
    int size,
    ThumbnailMethod thumbnailMethod,
  ) async {
    try {
      final directory = Directory(
        '${(await getTemporaryDirectory()).path}'
        '${Platform.pathSeparator}notification_avatars',
      );
      final name = avatarUrl.toString().hashCode.toUnsigned(32);
      if (directory.existsSync()) {
        final cached = directory.listSync().whereType<File>().firstWhereOrNull(
          (f) => f.uri.pathSegments.last.startsWith('$name.'),
        );
        if (cached != null) return cached.uri;
      }

      final bytes = await client.downloadMxcCached(
        avatarUrl,
        width: size,
        height: size,
        thumbnailMethod: thumbnailMethod,
        isThumbnail: true,
      );
      final isPng = bytes.length > 3 && bytes[0] == 0x89 && bytes[1] == 0x50;
      final file = File(
        '${directory.path}${Platform.pathSeparator}$name.${isPng ? 'png' : 'jpg'}',
      );
      await file.create(recursive: true);
      await file.writeAsBytes(bytes);
      return file.uri;
    } catch (e, s) {
      Logs().w('Unable to cache an avatar for a notification', e, s);
      return null;
    }
  }
}
