# Nexus Messenger — UI preview

This branch contains an independent, mobile-first frontend shell for the Nexus Messenger project.

## Run locally

Open `index.html` in a modern browser. No package installation or build step is required.

## Included

- Responsive chat list and conversation screen
- Search across chat names, handles, and visible message previews
- Personal/group filters
- Local demo message sending
- Local demo contact creation
- Profile/details panel and preview story controls
- Browser-local persistence for demo chats

## Important boundaries

- This is a frontend preview, not a production messenger.
- Messages and contacts are stored only in the current browser using local storage.
- No real authentication, server messaging, media upload, calls, encryption, or database connection is implemented.
- Connect the UI to the approved backend/API only after its contract is agreed with the backend team.

## Added in the next UI pass

- Settings dialog with name and theme preferences
- Experimental light theme
- Reset local demo state
- Contacts shortcut routes to personal chat filter

These are still browser-only interactions, not server-backed features.
