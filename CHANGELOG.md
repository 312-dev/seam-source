<!--
SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat

SPDX-License-Identifier: AGPL-3.0-or-later
-->

# Release notes

What changed in each version of Seam, newest first, written for the people who use it. The app shows
these notes after an update and in Settings > About, and `scripts/release-notes build` writes every
store's and update feed's notes from them, so this is the only place release notes are written.

How to write an entry, and the exact Markdown this file may use, is `docs/release-notes-style.md`.
`scripts/release-notes check` (run in CI) refuses anything else. Grayson approves every entry.

Developer history is the git log. FluffyChat's own changelog, up to the 2.11.6 Seam was built from, is
`docs/fluffychat-changelog.md`.

## [Unreleased]

## [2.13.16] - 2026-12-28

The Media page now hides what your chat hides: items from people you ignore and from history you deleted.

### Fixed
- Media in a chat's details showed photos, videos, files and links from people you had ignored. They
  stay hidden there, as they do in the chat.
- Media also showed items from before you deleted the chat. Those stay hidden as well. All of this was
  only ever on your own screen.

## [2.13.15] - 2026-12-26

When you tap Report on an error, Seam opens our support page and sends nothing about the error.

### Fixed
- Until now Report also put the error's details in that page's web address, so our website received
  them, and they could include user names, room IDs and server names.

## [2.13.14] - 2026-12-11

Seam's update check and its link to the source code work again.

## [2.13.13] - 2026-12-11

In the car, Android Auto reads your messages aloud and you reply by voice. The list of chats on the car's screen is off for now.

## [2.13.12] - 2026-12-10

On a Mac, zoom from the View menu, and the window buttons no longer cover All chats.

### Added
- **Zoom from the View menu.** On a Mac, View has Zoom In, Zoom Out and Actual Size, with Command and plus, minus or 0.

### Fixed
- On a Mac, the window buttons no longer cover the All chats menu when you zoom out.

## [2.13.11] - 2026-12-10

Write a message now and have it sent later.

### Added
- **Send later.** Hold the send button, or open the + menu, and pick a time. The message waits in
  the chat with a dashed outline; hold it to send now, change the time or cancel.

### Fixed
- On a computer, "Schedule message" in the + menu works again after you start typing.

## [2.13.10] - 2026-12-09

On a Mac, other programs can no longer read your chats out of Seam while it is open.

## [2.13.9] - 2026-12-09

Your chats on Mac and Windows are sealed to your computer, and a second tap takes back a reaction.

### Improved

- **Take back a reaction.** In a message's menu, the reaction you sent is highlighted. Tap it again
  to remove it.
- **Sealed to your computer.** On Mac and Windows, your chats and photos are stored encrypted with
  a key that never leaves your computer's security chip.
- **Private notifications.** On a Mac or PC, notifications hide who wrote and what they said
  while Seam is locked, unless you turn on "Show message content while locked".

### Fixed

- On a Mac, right-clicking a message opens its menu without selecting a word.

## [2.13.8] - 2026-12-09

Unlock Seam with your fingerprint or face, and a smoother photo picker.

### Improved

- **Unlock with your device.** The app lock asks for your fingerprint, face or your device's own
  password in place of a Seam PIN, and works on Windows too.
- **Smoother photo picker.** Photos follow the panel as you drag it open or closed, and the
  Gallery button stays highlighted while they show.

## [2.13.7] - 2026-12-07

Follow a whole thread in one tap, sort your chats into categories, and add a subject to emails.

### Added

- **Follow a thread.** Tap the replies under a message to see the whole thread over your chat, and
  answer it right there.
- **Chat categories.** Chats sort themselves into categories, and texts from businesses fold into their
  own rows. Set them up in Settings > Chat > Categories.
- **Email subjects.** Add a subject line when you write an email, and open any email's original layout
  from the link under its text.
- **Copy sign-in codes.** When a message holds a one-time code, Seam offers to copy it for 10 minutes.

### Improved

- **Seam in the Mac menu bar.** Seam sits in the menu bar, and the chat list's search and buttons move
  up into the window's title bar.
- **Faces in Mac notifications.** Notifications show the sender's picture, and the group's name in a
  group.
- **Link previews in your language.** Previews now load on your own device.

### Fixed

- Notifications on a Mac no longer repeat, and pasting the same photo twice attaches it once.

## [2.13.6] - 2026-12-06

A bolder app icon and tidier edges on a Mac.

### Improved

- **A bolder app icon.** The chat bubble fills more of the icon, so Seam is easier to spot.

### Fixed

- On a Mac, the chat pane sits evenly inside the window, clear of its rounded corner.

## [2.13.5] - 2026-12-06

A quicker way to start a chat.

### Fixed

- Typing an address to start a chat no longer freezes Seam.

## [2.13.4] - 2026-12-05

Email anyone, choose your address, and style every network.

### Added

- **Email anyone.** Start a chat with any email address.
- **Choose your address.** Pick the address your emails go from.
- **Your own icons.** Pick an icon for a network without a logo.

### Improved

- **Every network in Settings.** Each connected network gets its own color.
- **Group pictures.** Groups show their members' faces.

### Fixed

- Videos play on a Mac, and merged chats open on their latest messages.

## [2.13.3] - 2026-12-05

Link previews you can play, and clear word when a message doesn't go through.

### Added

- **Play videos and songs in the chat.** Videos and songs from popular sites play right in the
  conversation when you tap play.

### Improved

- **Cleaner link previews.** A link on its own shows as a card with a large picture and the
  title, without the long web address.
- **Know when a message didn't arrive.** When a connected app can't deliver your message, Seam
  marks it Not delivered and offers to send it again.

## [2.13.2] - 2026-12-05

A photo grid that follows your finger, and smarter chat merging.

### Improved

- **A photo grid that follows your finger.** Drag the photo grid up or down and it moves with you,
  then settles where you let go.
- **Smarter merge suggestions.** Seam suggests merging two chats with the same person when they
  share any phone number or email address.

### Fixed

- Notifications for chats you read on another device clear again.

## [2.13.1] - 2026-12-05

Smoother photo picking, and a clearer way to confirm another device.

### Improved

- **See where a confirmation went.** When you confirm this device from another one, Seam lists the
  devices it asked, and offers your recovery key if none of them is yours.

### Fixed

- The photo grid in a chat scrolls once you drag it up, and swiping down or pressing back closes it.
- Closing a photo with a quick swipe down no longer leaves a black screen.
- The chat list no longer leaves an empty band under the update banner.
- Confirming a device from another one closes the waiting screen on this one.

## [2.13.0] - 2026-12-04

Pick photos right in the chat, choose which address you send from, and see sharper profile pictures.

### Added

- **Photos right in the chat.** Pick photos from a grid under your message, without giving Seam access
  to your whole library.
- **Choose who it's from.** Pick which of your numbers or addresses a chat's replies come from.

### Improved

- **One Camera button.** Take a photo or record a video from the same button.
- **Quick actions that keep up.** Pin, mute, archive and mark as read take effect the moment you tap.
- **Sharper profile pictures.** Round pictures have smooth edges at every size.

### Fixed

- Tapping Retry on a message that failed to send moves it to the bottom of the chat. The unread line
  stays in place when you swipe to reply.

## [2.12.0] - 2026-12-04

All your chats in one place, with one conversation for each person.

### Added

- **One thread per person.** Chats with the same person on different networks become one conversation,
  and your replies go where they last wrote to you.
- **Read voice messages.** Show a transcript under any voice message, made on your device.
- **Every photo in one place.** Media in chat details gathers every photo, video and file a chat has
  shared.
- **See who's around.** Online status shows in chats and groups, and you can hide yours in Settings.

### Improved

- **Sending that keeps going.** Photos and videos finish sending after you leave Seam, and long videos
  are made smaller first.
- **Replies that land right.** Seam asks before a message would go out somewhere the conversation
  didn't come from, and offers another network when a send fails.

### Fixed

- Group chats from your bridges show as groups, and notifications say what kind of media arrived.
