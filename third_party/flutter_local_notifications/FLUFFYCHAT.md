# flutter_local_notifications 23.0.0, patched for FluffyChat

A copy of the pub.dev release (`lib/`, `android/`, `ios/`, `macos/`), used
through `dependency_overrides` in the app's `pubspec.yaml`.

The patch adds `AndroidNotificationDetails.bubbleActivity`: the class name of
an embeddable activity that shows the conversation as an Android chat bubble.
When it and `shortcutId` are set, on Android 10 and later the plugin attaches
`NotificationCompat.BubbleMetadata` with a mutable pending intent that starts
that activity with the shortcut ID as the `shortcutId` extra.

The patch also grants `com.android.systemui` read access to a message's
`dataUri` when it is a `content://` URI of the app's own provider, in
`createMessage` of `FlutterLocalNotificationsPlugin.java`, so the picture of a
`MessagingStyle` message shows.

The patch also adds `AndroidNotificationAction.clipboardText`: the action's
intent carries the text, and `ActionBroadcastReceiver` copies it to the
clipboard (as a sensitive clip on Android 13 and later) before handing the
action to Dart, since the background isolate that handles actions has no
activity for Flutter's clipboard.

The patch also adds `DarwinNotificationDetails.communication`, read on macOS
12 and later: `show` donates an `INSendMessageIntent` naming the sender (and
in a group the group's name; the group's picture needs
`INIntent.setImage(_:forParameterNamed:)`, which macOS lacks) and posts the content updated from
it, so the notification shows as a communication notification, with the
sender's picture in place of the app icon. Its optional `body` replaces the
notification's body when the system takes the intent, since the system
then shows the sender itself. Without the app's
`com.apple.developer.usernotifications.communication` entitlement the system
refuses, and the notification posts as it would without it.

Patched spots are marked `FluffyChat:` in
`lib/src/platform_specifics/android/notification_details.dart`,
`lib/src/platform_specifics/android/method_channel_mappers.dart`,
`android/.../models/NotificationDetails.java`,
`android/.../models/NotificationAction.java`,
`android/.../ActionBroadcastReceiver.java`,
`android/.../FlutterLocalNotificationsPlugin.java`,
`lib/src/platform_specifics/darwin/notification_communication.dart`,
`lib/src/platform_specifics/darwin/notification_details.dart`,
`lib/src/platform_specifics/darwin/mappers.dart` and
`macos/.../FlutterLocalNotificationsPlugin.swift` (plus the export in
`lib/flutter_local_notifications.dart`). To move to a newer
release, copy it over this one and reapply those hunks.
