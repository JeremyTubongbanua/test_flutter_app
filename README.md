# test_flutter_app

A Flutter chat app built on atPlatform using `at_client` and `at_client_flutter`.

## What This App Implements
- Full atSign authentication welcome screen with all 4 workflows:
1. Login from keychain
2. Onboard new atSign via registrar (CRAM)
3. APKAM enrollment for a new device
4. Login via `.atKeys` file
- Post-auth initialization via `AtClientManager.setCurrentAtSign(...)` with app namespace and storage preferences.
- In-app atSign management:
1. Switch atSign
2. Logout
3. Delete current atSign from this device
4. Export `.atKeys`
5. Clear all keychain atSigns
- Async chat messaging between two users using encrypted AtKeys and notifications.

## Node / atSign Mapping
- `Chat App User 1` => their own atSign (example: `@alice`)
- `Chat App User 2` => their own atSign (example: `@bob`)
- No backend node. Communication occurs via each user’s atServer.

## Namespace
- App namespace: `chatapp`
- All app data keys are stored under this namespace.

## Data Flow
Connection from your architecture page:
- `Chat App User 2 -> Chat App User 1` (`async`)

Runtime behavior:
1. Sender writes a message AtKey with `put(... useRemoteAtServer=true)` so it is pushed directly to cloud secondary.
2. Sender optionally triggers near real-time delivery hint via `notificationService.notify(NotificationParams.forUpdate(...))`.
3. Recipient loads conversation by reading shared keys from remote secondary (`getAtKeys(... useRemoteAtServer=true)` + `get(... useRemoteAtServer=true, bypassCache=true)`).

## AtKey Table
| Purpose | Key Format | Owner | Shared With | Notes |
|---|---|---|---|---|
| Chat message | `@peer:message.<epochMillis>.chatapp@sender` | Sender | Peer | Encrypted by default, one key per message |

## Message JSON Format
Stored as JSON string value in each `message.<id>` key:

```json
{
  "id": "1740500000000",
  "text": "hello",
  "from": "@alice",
  "to": "@bob",
  "createdAt": "2026-02-25T12:34:56.000Z"
}
```

## Notification Pattern
- Operation: `NotificationParams.forUpdate(key, value: payload)`
- Subscription: `notificationService.subscribe(regex: '.*message.*\\.chatapp.*', shouldDecrypt: true)`

## Config Used
- Registrar service (for onboarding):
  - URL: `my.atsign.com`
  - API key: `5f93a2fa-2e3b-4332-9924-c29cc6e164ba`
- Root domain default: `AtRootDomain.atsignDomain`

## atKeys File Management
- Login from `.atKeys`: uses `AtKeysFileDialog` and `FileAtKeysIo`.
- Export `.atKeys`: app prompts for file location and writes keys using `FileAtKeysIo.write(...)`.
- Filename convention expected by login parser: `<atsign>_*.atKeys` (example: `@alice_key.atKeys` or `alice_key.atKeys`).

## Important Constraints
- App chat data is stored as AtKeys only (no local file persistence for application state).
- `.atKeys` files are used strictly for auth backup/import/export.

## Run
```bash
flutter pub get
flutter run
```
