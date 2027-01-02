# Following, rebuilt: features and design

Every feature of the current app stays, looking about the same. Only how it works changes.

## Features

**Home, top line**: "12/120 stories seen" (people whose stories are all seen); Load offline stories
button with its states (Loading 3 of 20, N available offline, Offline · N available).

**Everyone's in the row**: Instagram's list stops at 150 people (120 described, 30 as ids). The rest come from the list of who you
follow, read out of sight as the app opens (12 pages at once), every 3 hours (again sooner if the row shrinks; retried after a refusal). Nobody leaves the row before their last story ends.

**Story row**: Instagram's order. Colored ring = something unseen (green: for Close Friends), gray = all seen. Marks: repost
(wins) or video; red when a download skipped that person. While any are saved: saved and unwatched
first, saved and watched, shared posts only, videos only, already seen. Offline: people who can't be
opened are dimmed. Your own story shows only while you have one up.

**Reposts**: a post shared by 3+ people is one bubble, "N reposted" (setting). Its viewer shows each
copy, who reposted it, what each added (text outside the post, other things, nothing), "New since you
last opened" and "Previously seen". Nothing is sent as seen from it. Not downloaded. Names open
profiles. Tap for the next copy, swipe sideways for the next person, up for the list, down to close.

**Stories**: tap forward or back, a photo stays 6 s and a video its length (hold: only the story shows; let go: paused until you move on or press play), tap a visible
tag or the shared post to open it over the story (hidden tags are listed below; setting to hide them), swipe sideways for the next person, down to close,
like, reply, mute, links, mentions, shared post. Song name on a photo with music.
The menu behind the settings icon says whether they follow you (asked for when it opens); so does their profile, after the "..." next to their name. A setting for each. Someone's profile has no bar with their name at the top, just the app's Back button. "About this account" in the menu behind the settings icon: what Instagram says (date joined, country, verified and so on). Eye button on every
story Instagram hasn't been told about: a view is sent when you move on, unless you tap the eye (white: left unseen, its ring stays
red everywhere in the app; grey: it will be sent; watching a hidden one again keeps it hidden and says so). Once it's sent there's no eye.
The same viewer opens from anyone's ring or a story link on Instagram's pages (profiles, posts, search, chats), with the same marks.
Instagram's own viewer is only for your own story, highlights, polls and that menu; it never sends views of other people's stories.
Going back to someone lands on the story of theirs you saw last. Likes and replies count as sent only once
Instagram's answer says so (`QueryName.accepted`).
A like Instagram turns down is undone at once, with a buzz and a message. Green star: a story for Close Friends.
Reposted videos: 1×/2× button (back to 1× for each story), and opening the post goes on from the same spot.

**Offline stories**: saves everyone with an unwatched photo of their own (photos first, then reposts,
then videos). Resumes after signal loss. Same timer as online stories.
Views, likes and replies wait and are sent once online. Saved files go once Instagram has been told,
when they expire, or on force close. Tap the green label to clear.

**Feeds**: Friends (private accounts, newest first), Following (accounts you follow, Instagram's
order), All (off by default). Default feed setting. Never an old copy of the feed. No ads.
"You're all caught up" with the drawn check, haptic, story count, "View earlier posts" (seen, not liked).

**Post**: picture, name, bio (hide or show per person; follower limit), location, photos and videos
with "1/7" and dots (hold the dots and move sideways to go through them), tags on tap, double tap to like, like, comments with count, share, menu (bio,
mute, unfollow asks twice), save, "Liked by", caption with more (the photo's own if each has one), "View all N comments", red date when
old. Videos: Apple's controls, Picture in Picture, 1x/2x.

**Search** (Explore setting), **Messages** (unread badge, tab bar hidden in a chat), **Profile** (own
look, settings and refresh icons, saved picture shown while loading). On those pages: Mute in profile
and story menus, profile picture full screen, confirm before liking an old post or reposting, 2x,
simpler Share sheet, no Reels, ads, Threads or "Use the app".

**App**: all settings, muted accounts in step with Instagram, haptics, grayscale, light and dark,
refresh banner and guide, update check, feedback.

## Design

1. **Native screens.** Home, the story row and all story viewers are SwiftUI. Instagram's own pages are
   used only for Search, Messages, Profile and an opened post, profile or comments.
2. **One connection.** `Instagram` holds a hidden browser on an empty page at an instagram.com address, which
   has your sign-in and needs no download. Requests go through it: a feed page is about 32 KB, the story row 38 KB. No Instagram
   page has to load for Home.
3. **Rules live in `Core`**, plain Swift with no screens or network, covered by tests (`swift test`).
4. **Viewers play a fixed list.** Nothing outside can add, remove or reorder what is being watched.
   Deleting saved files waits until the viewer closes.
5. **One outbox** for views, likes, replies and saves: kept on the phone, sent in order, retried on no
   signal, dropped if Instagram refuses. A reply keeps one id, so a retry can't send it twice.
6. **Every web page has a visible state**: loading, ready, or failed with Try again. Never plain white.
7. **Debug builds never write to Instagram** unless told to (`debug.sendForReal`).

## If Instagram changes something

- Request ids: `Core/Queries.swift` (defaults). When one is refused, the app looks the
  new one up on Instagram's home page and your own story page, by itself (`Teacher`).
- Its web pages: `Resources/pages.js` and `Resources/instagram.json`.
