// SPDX-FileCopyrightText: 2026 312.dev LLC
//
// SPDX-License-Identifier: AGPL-3.0-or-later OR LicenseRef-312dev-Commercial
// Additional terms apply under section 7 of the AGPL: see ADDITIONAL-TERMS.md.

/// The icon of a bridged network that has no logo of its own. A bridge
/// usually gives its space (the network's folder) the network's logo; one
/// that does not, such as a bridge the user wrote, shows the network's
/// initial, unless the user picked one of [NetworkIcons.choices] for it in
/// style settings. Picks are stored and synced with the network colours
/// (see [NetworkColors.pickIcon]). A logo always wins over a pick.
library;

import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

abstract class NetworkIcons {
  /// The icons on offer, by the name they are stored under. The names are
  /// those of Material Symbols, which the picker's search matches, so they
  /// must not change once stored.
  static const choices = <String, IconData>{
    'mail': Icons.mail_outline,
    'alternate_email': Icons.alternate_email,
    'inbox': Icons.inbox_outlined,
    'send': Icons.send_outlined,
    'chat': Icons.chat_outlined,
    'chat_bubble': Icons.chat_bubble_outline,
    'forum': Icons.forum_outlined,
    'question_answer': Icons.question_answer_outlined,
    'message': Icons.message_outlined,
    'sms': Icons.sms_outlined,
    'mark_chat_unread': Icons.mark_chat_unread_outlined,
    'phone': Icons.phone_outlined,
    'smartphone': Icons.smartphone_outlined,
    'voicemail': Icons.voicemail_outlined,
    'videocam': Icons.videocam_outlined,
    'video_call': Icons.video_call_outlined,
    'mic': Icons.mic_none_outlined,
    'headset_mic': Icons.headset_mic_outlined,
    'contacts': Icons.contacts_outlined,
    'person': Icons.person_outline,
    'group': Icons.group_outlined,
    'groups': Icons.groups_outlined,
    'diversity_3': Icons.diversity_3_outlined,
    'family_restroom': Icons.family_restroom_outlined,
    'favorite': Icons.favorite_outline,
    'home': Icons.home_outlined,
    'work': Icons.work_outline,
    'business': Icons.business_outlined,
    'school': Icons.school_outlined,
    'public': Icons.public_outlined,
    'language': Icons.language_outlined,
    'link': Icons.link,
    'cloud': Icons.cloud_outlined,
    'rss_feed': Icons.rss_feed,
    'newspaper': Icons.newspaper_outlined,
    'article': Icons.article_outlined,
    'feed': Icons.feed_outlined,
    'campaign': Icons.campaign_outlined,
    'notifications': Icons.notifications_outlined,
    'calendar_month': Icons.calendar_month_outlined,
    'event': Icons.event_outlined,
    'schedule': Icons.schedule_outlined,
    'task_alt': Icons.task_alt,
    'checklist': Icons.checklist,
    'sticky_note_2': Icons.sticky_note_2_outlined,
    'description': Icons.description_outlined,
    'folder': Icons.folder_outlined,
    'attach_file': Icons.attach_file,
    'photo_camera': Icons.photo_camera_outlined,
    'image': Icons.image_outlined,
    'photo_library': Icons.photo_library_outlined,
    'movie': Icons.movie_outlined,
    'music_note': Icons.music_note_outlined,
    'headphones': Icons.headphones_outlined,
    'podcasts': Icons.podcasts_outlined,
    'live_tv': Icons.live_tv_outlined,
    'sports_esports': Icons.sports_esports_outlined,
    'videogame_asset': Icons.videogame_asset_outlined,
    'casino': Icons.casino_outlined,
    'extension': Icons.extension_outlined,
    'sports_soccer': Icons.sports_soccer_outlined,
    'sports_basketball': Icons.sports_basketball_outlined,
    'fitness_center': Icons.fitness_center_outlined,
    'directions_run': Icons.directions_run_outlined,
    'pets': Icons.pets_outlined,
    'park': Icons.park_outlined,
    'eco': Icons.eco_outlined,
    'local_florist': Icons.local_florist_outlined,
    'restaurant': Icons.restaurant_outlined,
    'local_cafe': Icons.local_cafe_outlined,
    'local_bar': Icons.local_bar_outlined,
    'shopping_cart': Icons.shopping_cart_outlined,
    'shopping_bag': Icons.shopping_bag_outlined,
    'storefront': Icons.storefront_outlined,
    'sell': Icons.sell_outlined,
    'payments': Icons.payments_outlined,
    'credit_card': Icons.credit_card_outlined,
    'account_balance': Icons.account_balance_outlined,
    'savings': Icons.savings_outlined,
    'receipt_long': Icons.receipt_long_outlined,
    'flight': Icons.flight_outlined,
    'directions_car': Icons.directions_car_outlined,
    'train': Icons.train_outlined,
    'map': Icons.map_outlined,
    'place': Icons.place_outlined,
    'travel_explore': Icons.travel_explore_outlined,
    'code': Icons.code,
    'terminal': Icons.terminal,
    'bug_report': Icons.bug_report_outlined,
    'build': Icons.build_outlined,
    'settings': Icons.settings_outlined,
    'memory': Icons.memory_outlined,
    'computer': Icons.computer_outlined,
    'dns': Icons.dns_outlined,
    'router': Icons.router_outlined,
    'smart_toy': Icons.smart_toy_outlined,
    'hub': Icons.hub_outlined,
    'lock': Icons.lock_outline,
    'security': Icons.security_outlined,
    'key': Icons.key_outlined,
    'shield': Icons.shield_outlined,
    'star': Icons.star_outline,
    'bolt': Icons.bolt_outlined,
    'lightbulb': Icons.lightbulb_outline,
    'rocket_launch': Icons.rocket_launch_outlined,
    'celebration': Icons.celebration_outlined,
    'emoji_emotions': Icons.emoji_emotions_outlined,
    'local_hospital': Icons.local_hospital_outlined,
    'medical_services': Icons.medical_services_outlined,
    'volunteer_activism': Icons.volunteer_activism_outlined,
    'church': Icons.church_outlined,
    'palette': Icons.palette_outlined,
    'brush': Icons.brush_outlined,
    'book': Icons.book_outlined,
    'menu_book': Icons.menu_book_outlined,
    'science': Icons.science_outlined,
    'psychology': Icons.psychology_outlined,
    'support_agent': Icons.support_agent_outlined,
    'handshake': Icons.handshake_outlined,
    'apartment': Icons.apartment_outlined,
    'construction': Icons.construction_outlined,
  };

  /// [name] as the picker labels it: `sports_esports` is "sports esports".
  static String label(String name) => name.replaceAll('_', ' ');

  /// The icon picked for [bridgeId], or null for none (or a name this
  /// version does not offer).
  static IconData? of(String? bridgeId) {
    if (bridgeId == null) return null;
    final name = NetworkColors.iconPickedFor(bridgeId);
    return name == null ? null : choices[name];
  }

  /// The icon a network shows in place of its initial: the pick for
  /// [bridgeId], unless the network's [space] has a logo.
  static IconData? forNetwork(Room? space, String? bridgeId) =>
      space?.avatar != null ? null : of(bridgeId);

  /// The icon [space], a network's folder, shows in place of its initial
  /// (see [forNetwork]).
  static IconData? forSpace(Room space) =>
      space.avatar != null ? null : of(bridgeIdOfSpace(space));

  /// The bridge whose chats [space] holds: that of its first bridged
  /// chat the account has, else the one its own bridge state names. Null
  /// for a space with neither. A room that is not a space, which has no
  /// children, goes by its own bridge state alone.
  static String? bridgeIdOfSpace(Room space) {
    if (!space.isSpace) return NetworkColors.bridgeIdOfRoom(space);
    for (final child in space.spaceChildren) {
      final roomId = child.roomId;
      if (roomId == null) continue;
      final room = space.client.getRoomById(roomId);
      if (room == null || room.isSpace) continue;
      final bridgeId = NetworkColors.bridgeIdOfRoom(room);
      if (bridgeId != null) return bridgeId;
    }
    return NetworkColors.bridgeIdOfRoom(space);
  }
}
