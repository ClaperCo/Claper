## v3.4.0

### ⚠️ Breaking changes

- The legacy OpenID Connect provider configured through the `OIDC_*` environment variables is gone: none of those variables is read at boot any more, no provider is built from them, and the `/users/oidc` and `/users/oidc/callback` routes no longer exist. An installation that configured its OIDC only through those variables **loses its OIDC sign-in** and must recreate its provider in `/admin/oidc_providers`. The email-confirmation endpoints, which serve every provider, moved from `/users/oidc/confirm*` to `/users/auth/confirm*`.
- OIDC providers now live in the `oidc_providers` table only. An administrator adds, edits and disables them from `/admin/oidc_providers`, and each active provider gets its own button on the login page.
- `OIDC_PROPERTY_MAPPINGS` and `OIDC_AUTO_REDIRECT_LOGIN` are gone with the rest: the claim names the mapping declared were read from the environment for **every** provider, stored ones included, so `roles`, `organization` and `photo_url` are no longer filled in, and `/users/log_in` no longer redirects to a provider on its own.
- `OIDC_TRUST_EMAIL_VERIFIED` is gone too: no provider's `email_verified` claim is trusted any more, so the first sign-in of **every** new identity (issuer and subject), whether or not it matches an existing account, and the next sign-in of an existing but never-verified identity go through the emailed confirmation. The variable already defaulted to `false`, so an installation that kept the default sees no change; only one that had set it to `true` loses the shortcut.
- `DISABLE_PASSWORD_LOGIN` and `ENABLE_ACCOUNT_CREATION` are no longer read: neither at boot nor at runtime, and neither is recorded in the database at start-up. Both switches live in the `global_configs` table only, and the administrator changes them from `/admin/settings`.
- An installation whose environment or config file sets `DISABLE_PASSWORD_LOGIN=true` restarts with password login **enabled**. The switch is `false` until an administrator turns it on in `/admin/settings`.
- An installation whose environment or config file sets `ENABLE_ACCOUNT_CREATION=false` restarts with account creation **enabled**, the default value.
- The `disable_password_login` switch only takes effect while at least one OIDC provider is **active in the database**. With no active provider, the setting has no effect and password login stays available.

### Upgrade notes

- `DISABLE_PASSWORD_LOGIN` and `ENABLE_ACCOUNT_CREATION` are no longer read from the environment: set both from `/admin/settings` instead. An installation that relied on them starts with password login and account creation **enabled** until you do.
- The `OIDC_*` variables and `.env.sample`'s OIDC block are gone. Recreate your provider in `/admin/oidc_providers` before upgrading: an instance whose only OIDC configuration was the environment loses that sign-in. Then change the redirect URI registered at your identity provider from `/users/oidc/callback` to `/users/auth/<slug>/callback`, where `<slug>` is the provider's slug in `/admin/oidc_providers`: the old callback now answers 404.

### Features

- Configure OIDC providers from the admin panel (`/admin/oidc_providers`): several providers can be active at once, each with its own issuer and credentials, all stored in the database. (#276)
- Password login and account creation are switches in `/admin/settings`, stored in the database. (#276)

## v3.3.0

### Upgrade notes

- Terminating inactive events is disabled by default. Visits are only recorded from this version on, so before that many days have passed since the upgrade, an event in use without a recent slide change or message could be terminated. Enable it with `EVENT_INACTIVITY_DAYS=14` once 14 days have passed, after checking what the first run would do with `bin/claper rpc "IO.inspect(Claper.Workers.TerminateInactiveEvents.preview(14))"`.
- Events inactive for more than a day beyond the delay are terminated without a recap email, so the first run doesn't email owners about all their old events.

### Features

- Terminate events without an end date after `EVENT_INACTIVITY_DAYS` days without attendee or facilitator activity (disabled by default).

### Fixes and improvements

- Fix event view preference flash on reload

### Security

- Enforce bcrypt 72 bytes password limit
- Ignore client-supplied presentation and LTI fields when editing quizzes, polls and forms.
- Only accept poll votes for polls that belong to the event.
- Rate limit audience reactions per participant and per event to bound their broadcast to every connected client.
- Store only the session token in the session cookie instead of the full user record.

## v3.2.0

### Features

- Add Word Clouds interaction (#254)
- Audit logs for rate limits and suspicious submissions
- Admin can disable a user (soft delete), re-enable them, or permanently delete a user with their events and audit logs (their interactions in other events are kept anonymously)
- Admin user details page lists the events owned by the user
- Disable and delete actions are on the admin user and event details pages

### Fixes and improvements

- Fix the transcription API key appearing cleared one day after it was saved.
- Fix attendee page crashing when a poll option or vote click arrives after the presenter switched to another interaction.
- Fix scoring on CSV export of quizzes

### Security

- Parse custom embeds into HTTP(S)-only iframe attributes and render escaped HTML.
- Improve URL filtering of embeds.
- Escape quiz titles, questions and options in QTI exports.
- Ignore client-supplied event ownership fields on updates; ownership can only be assigned when creating an event.
- Fix security enrollment for LTI platforms and admin option to disable the feature.
- Enforce one poll ballot per participant and one quiz submission per question, including concurrent requests.
- Prevent OIDC account takeover through email claims.
- Fix `disconnected_from` that discloses event names by only filtering with UUID.
- Restore `SAMEORIGIN` framing protection on `/` and `/join`.

## v3.1.2

### Features

- Add Word Clouds interaction (#254)

### Security

- Prevent public signup from assigning privileged roles or bypassing email confirmation through client-supplied account fields.
- Remove the unused slide-image export endpoint that passed client-supplied images to ImageMagick.
- Prevent cross-event access to transcription controls and keep edited configurations bound to their authorized presentation.

## v.3.1.1

### Features

- Add Japanese translation (#258)

### Fixes and improvements

- Fix crash caused by duplication of events with too long names
- Fix missing locales for emails and admin (#265 #266 #267)

## v.3.1.0

### Features

- Add replies to messages (#241)

### Fixes and improvements

- Fix datetime being reset at every changes
- Fix account creation with a soft-deleted email
- Fix interaction list paging on resize
- Fix removed facilitators being restored when adding a replacement
- Remove Alpine.js (#262)
- Update to Elixir 1.16 version and others dependencies (new Oban schema v14)

### Security

- Raise Cowboy, Mint, HPAX and Postgrex floors to exclude versions affected by CVE.

## v.3.0.0

### Features

- Redesign the manager, dashboard and waiting screen
- Redesig attendee room and interactions.
- Redesign event creation/editing and file-upload flow.
- Embed slide preview mode and collapsible live captions.
- Add native, locale-aware date and time picker.
- Add new global interaction: realtime transcription with Mistral API
- Add drag-and-drop for interactions and slides
- Add first name and last name informations for users
- Add search bar for events

### Fixes and improvements

- Improve performance of preview with thumbnails
- Improve translations
- Fix admin stats calculation

## v.2.5.2

### Fixes and improvements

- Add Swedish translation (#228)
- Add PageUp and PageDown support for slide navigation (#227)

## v.2.5.1

### Security

- Update JS dependencies with high CVE

### Fixes and improvements

- Fix form submissions losing values when field names contain spaces or non-word characters

## v.2.5.0

### Features

- Add audit log (#214)

### Security

- Fix stored XSS vulnerability in custom embed iframes via input sanitization with attribute whitelisting
- Fix XSS vulnerability in URL link formatting by escaping user-submitted URLs
- Fix IDOR on form export endpoint by adding authorization check
- Fix cross-event IDOR on polls, quizzes, forms, embeds, and posts by enforcing event-scoped resource access in context layer
- Fix atom exhaustion DoS by replacing `String.to_atom/1` on user input with explicit whitelists (8 locations)
- Add rate limiting on authentication endpoints using Hammer 7.0

### Fixes and improvements

- Fix date picker crash when hook is destroyed before initialization
- Fix date picker crash for unsupported browser locales
- Fix form submission crash for anonymous attendees
- Improve SMTP config and handling (#197)
- Fix presentation slides URL (#200)
- Fix custom S3 endpoint (#199)
- Fix quizz real time average score update and id duplication
- Fix crash when broadcasting events to leaders with unregistered emails
- Fix OIDC compatibility with providers like Authelia and Microsoft Entra ID (#216) (#143) (#195)
- Fix manager and presenter views while presentation conversion has no slide count yet
- Fix crash on event manager pages when an event has multiple activity leaders

## v.2.4.0

### ⚠️ Breaking changes 

- S3 variables are now named: S3_ACCESS_KEY_ID, S3_SECRET_ACCESS_KEY, S3_REGION and S3_BUCKET
- Users now have roles. Refer to the `roles` table and assign a role to a user with the `role_id` column in the `users` table.

### Features

- Add Admin Panel to manage users and presentations
- Add user roles: user, admin
- Add `LANGUAGES` setting to configure available languages in the app
- Add hideable presenter attendee count (#183 #155)
- Add Hungarian translation (#161)
- Add Latvian translation (#163)
- Add custom S3 endpoint with `S3_SCHEME`, `S3_HOST`, `S3_PORT` and `S3_PUBLIC_URL`

### Fixes and improvements

- Upgrade JS dependencies
- Upgrade Elixir dependencies, including Phoenix Live View to 1.0.17
- Upgrade to Tailwind 4+
- Refactor view templates to use {} instead of <%= %>
- Fix event name validation to be required
- Docker image is now using Ubuntu instead of Alpine for better dependencies support
- Fix scrollbar not showing in event manager when no presentation file (#164) (@aryel780)
- Fix settings scroll for small screen (#168)
- Fix duplicate key quiz when duplicate (#182)
- Fix email change confirmation (#172)
- Fix italian translation (#179)
- Fix random poll choices (#184)

## v.2.3.2

### Fixes and improvements

- Add PKCE support for OpenID Connect (#134) (@onyedikachi-david)
- Fix settings panel on tablet-sized screens (#121)
- Fix question counting for quiz component
- Fix embed deletion bad keys for attendees
- Fix event name length validation (min: 5, max: 50)
- Fix event code length validation (min: 5, max: 10)
- Fix presentation upload progress when editing an event

## v.2.3.1

### Fixes and improvements

- Improve performance of presentation to load slides faster
- Fix manager layout on small screens
- Add clickable hyperlinks in messages
- Improve quiz export
- Add option to force login to submit quizzes
- Fix url with question mark being flagged as a question

## v.2.3.0

### Features

- Add quizzes interaction with LTI AGS integration and QTI export
- Add join link in manager view to join attendee room more easily
- Export all interactions to CSV in the reports view
- Add Oban for asynchronous jobs (mailer and LMS API calls)

### Fixes and improvements

- New report view with better metrics and tab-view for all interactions
- Improve design improvements for interaction boxes in attendee room
- Fix engagement rate stats
- Add button to trigger product tour instead of automatically starting it
- Improve design and UX for interactions and presentation settings in the manager view
- Add pagination for events on the dashboard
- Fix STMP adapter to work with secure connection
- Add soft delete for user accounts

## v2.2.0

### Features

- Add duplicate feature on finished events
- Add italian translation (thanks to @loviuz and @albanobattistella)
- Add EMAIL_CONFIRMATION environment variable to disable or enable email confirmation after registration

### Fixes and improvements

- Improve performance of global reactions
- Change QR Code background color to white
- Improve auto scroll of messages on the manager
- Fix pinning of questions
- Fix name picker being empty during a reconnect
- Change wording for more options dropdown and access
- Fix dropdown position to be on the front of other elements
- Owner and facilitators of the event can now join the attendee room before the event starts
- Fix email templates

## v2.1.1

### Fixes and improvements

- Fix OIDC to allow only client_secret_basic and client_secret_post auth methods
- Fix minimum length for 2 characters messages
- Fix poll option order
- Fix translations for current interactions
- Improve poll results UI
- Optimize resource usage of the manager when attendees join the event
- Fix duplicate event being inaccesible

## v2.1.0

### Features

- LTI 1.3 integration (Beta)
- OpenID Connect integration
- New layout for presentation manager
- Duplicate event feature

### Fixes and improvements

- Improve embeds integration for better compatibility with different providers
- Add an option to polls to show results to attendees

### Fixes and improvements

- Fix input length validation for polls

## v2.0.1

### Features

- Add Dutch translation #91 (@robinaartsma)
- Add dynamic layout for the presenter view

### Fixes and improvements

- Fix responsive layout on dashboard
- Fix presenter layout with embeds when messages are hidden
- Fix missing stream for form submits
- Fix unknown locales
- Fix embeds when updated
- Add validation to avoid user to self assign as a facilitator
- Toggle for message reactions is replaced with toggle for message and global reactions
- Improve embed integration in presenter view

## v2.0.0

### Features

- Add dynamic layout in the manager view
- Add quick event feature
- Add question feature
- Add toggle for message reactions in attendees room
- Add toggle for polls results in attendees room
- Add delete account button in user settings
- Add language switcher in user settings
- Add tour guide for new users
- Add headers to exported CSV in reports
- Add spanish locale (#84) (@eduproinf)

### Fixes and improvements

- Improve Docker image to support both ARM and AMD64 architecture
- Change date picker for a more user-friendly one
- Upgrade Ecto, Phoenix and LiveView
- Fix user avatars in reports
- Fix average voters stats
- Fix some UI/UX issues
- Remove end date for events
- Replace `ENDPOINT_PORT` and `ENDPOINT_HOST` with `BASE_URL` environment variable
- Add `SAME_SITE_COOKIE` and `SECURE_COOKIE` environment variables

## v1.7.0

- Add keyboard shortcuts to control settings (#64) (@Dhanus3133)
- Add embed (Youtube or any web content) as an interraction (#72) (@Dhanus3133)
- Add pinned messages (#62) (@haruncurak)
- Add reset password feature
- Add indication when a form is saved
- Add Postmark adapter
- Add the ability to send mail to facilitators invited to manage an event
- Allow navigation within presenter window (#63) (@railsmechanic)
- Change default avatar style
- Security updates

## v1.6.0

- Improve QR code readability
- Add ARM Docker image
- Refactor all runtime configuration
- Improve local storage with PRESENTATION_STORAGE_DIR environment variable
- Fix poll/form panel scroll on mobile
- Fix message length validation
- Fix message word break
- Fix date translations
- Minor fixes on form management

## v1.5.0

- Add a nickname feature and toggle button to avoid anonymous messages
- Add url information on the instruction page with QR Code
- Add German locale (thanks to @Dynnammo)
- Update Moment Timezone, Moment to patch security vulnerabilities
- Update TailwindCSS 2 to 3
- Fix layout on the moderator page for messages list
- Fix event link color being white

## v1.4.1

- Add GS_JPG_RESOLUTION environment variable to configure the resolution of the JPG generated from PDF (#40 - thanks @mokaddem)
- Fix MAX_FILE_SIZE_MB not being updated

## v1.4.0

- Migrate to Phoenix 1.7
- Migrate to Liveview 0.18
- Add multiple choice poll
- Add feature to import all interactions from another presentation
- Add MAX_FILE_SIZE_MB environment variable to limit file upload size
- Add feature to deactivate messages during a presentation

## v1.3.0

- Add Form feature to collect data from your public
- Improve docs for Docker Compose
- Improve Docker Compose file reference

## v1.2.1

- Fix presenter url (400 error in production)

## v1.2.0

- Added password change form in settings
- Added more documentation on deployment in production

## v1.1.1

_Security updates_

- Added `ENABLE_MAILBOX_ROUTE`, `MAILBOX_USER` and `MAILBOX_PASSWORD` environment variables to enable/disable route to local mailbox (`/dev/mailbox`) and basic auth (optional)
- Restricted `/users/register` route if `ENABLE_ACCOUNT_CREATION` is false

## v1.1.0

- Added password authentication
- Removed passwordless authentication
- Disabled email verification
- Added new `ENABLE_ACCOUNT_CREATION` environment variable to enable or disable user registration
- Improved french localization

## v1.0.0

This is the first version of the open-source project. Feel free to contribute!
