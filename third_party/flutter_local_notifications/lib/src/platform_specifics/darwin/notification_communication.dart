// FluffyChat: a message notification restyled as a communication
// notification (macOS 12 and later): the sender's picture in place of the
// app icon, which shows small on it, and in a group the group's name. See
// FLUFFYCHAT.md.

/// Who a message notification is from, for the system to show it the way
/// Messages shows one. The plugin donates an `INSendMessageIntent` built
/// from it and updates the notification's content from the intent. Without
/// the communication notifications entitlement the system refuses, and the
/// notification shows as it would without this.
class DarwinNotificationCommunication {
  /// Constructs an instance of [DarwinNotificationCommunication].
  const DarwinNotificationCommunication({
    required this.conversationIdentifier,
    required this.senderIdentifier,
    required this.senderName,
    this.senderImagePath,
    this.groupName,
    this.body,
  });

  /// The same for every message of one conversation.
  final String conversationIdentifier;

  /// The same for every message of one sender.
  final String senderIdentifier;

  /// The sender's name, which the system shows as the title, or in a group
  /// beside the group's name.
  final String senderName;

  /// A local image file of the sender's picture.
  final String? senderImagePath;

  /// The name of the group the message is in; null for a one-to-one chat.
  final String? groupName;

  /// The body the notification shows as a communication notification,
  /// where the system names the sender itself; null keeps the
  /// notification's own body. That body stays for when the system refuses.
  final String? body;

  /// The map the platform side reads.
  Map<String, Object?> toMap() => <String, Object?>{
    'conversationIdentifier': conversationIdentifier,
    'senderIdentifier': senderIdentifier,
    'senderName': senderName,
    'senderImagePath': senderImagePath,
    'groupName': groupName,
    'body': body,
  };
}
