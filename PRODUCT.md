# Product

<!-- impeccable:product-schema 1 -->

## Platform

macOS native desktop app, with an independent Windows x64 Electron application in windows/

## Stack

SwiftUI native macOS desktop app. Credentials use the existing owner-only local vault to avoid repeated system Keychain authorization prompts.

The Windows version uses Electron with a sandboxed renderer, per-account persistent browser partitions, Windows DPAPI-encrypted local state, and the same portable encrypted-backup protocol. It reuses the macOS portal check-in and AgentRouter GitHub JavaScript resources without changing the SwiftUI architecture.

## Users

The primary user manages one or more API relay services and multiple API keys for each service.

## Product Purpose

Keep API relay addresses and their keys organized in one local desktop tool. Success means the user can find a service, identify a key, copy it when needed, and verify that a key can reach its configured endpoint.

## Capabilities and Constraints

- The default workbench summarizes provider, account, API key, enabled-key, and balance totals, and links each provider to its detail view.
- The app reads a public community-site catalog from the repository's versioned JSON document. Each entry has a stable ID, display name, invitation URL, and API URL. The clients refresh the catalog at startup or on request, cache the last valid result, and fall back to the built-in list when no cache is available. Directory addresses are hidden in the UI and copied on request; creating a provider uses the selected entry's actual URLs. Catalog edits do not require an application release.
- A relay service has one official website and one API request URL.
- Each relay service contains multiple named accounts, and each account can contain multiple named API keys.
- An account can store its display name, login username, and login password.
- Keys can be enabled or disabled, copied, edited, and tested individually. Account details support name search, enabled-state filtering, selection, and sequential batch connection tests. The latest test outcome and timestamp persist with each key.
- Each account can open the provider's official website in an isolated, persistent in-app browser session. When the user clicks the fill action, the app fills saved login credentials into visible login fields only on the registered website origin and never submits the form.
- Each account can check in manually or enable daily check-in at a configurable local time while the app runs. AgentRouter check-in starts a fresh GitHub OAuth login in that account's isolated browser session. Saved GitHub username, password, and optional TOTP are only used when automatic credential filling is enabled. Results and daily attempt records are persisted, and an unconfirmed reward is not reported as successful. Captcha and expired sessions require user attention in the login window.
- The workbench and provider account section offer manual batch check-in with account selection, sequential execution, progress, per-account results, and cancellation. Accounts that already completed today's check-in are skipped.
- After login, the app discovers same-origin API requests loaded by the current management page and probes New API / One API and standard Sub2API read-only endpoints to sync API keys, account balance, and the site's model catalog. Sub2API API Key results are paginated with a 1,000-item safety cap, and a partial result is never written. The optional Sub2API model-plaza endpoint can be disabled by a deployment. When data is loaded only on a separate management page, the user opens that page in the in-app browser and retries. Optional same-origin endpoint and JSON field configuration supports other portal implementations.
- A global setting can enable read-only scheduled balance probes for every account with a registered website. The default interval is 24 hours and can be set from 6 to 168 hours. Probes reuse each account's persistent browser session, update only its balance and probe record, retry failures hourly, and run while the app is open and the device is awake. The setting and per-account result are included in encrypted backups and JSON exports.
- Login usernames and service metadata are stored in local provider metadata. Passwords and API keys are stored in the owner-only local credentials file with directory mode 700 and file mode 600. The app can fill login credentials into the registered website after an explicit user action, but does not read credentials from the webpage.
- Synced account balances and model names are stored in local provider metadata and summarized on the workbench.
- The workbench's site-wide model catalog comes from an automatically detected or configured site catalog endpoint. Models discovered through an individual API key's `/models` response remain key-scoped and are shown separately in account details.
- The first version manages credentials locally. It does not proxy requests or rotate keys for other applications.
- Connection tests use the OpenAI-compatible `GET /models` endpoint.
- Metadata and the local credential vault are stored in the user's Application Support directory. Credential file contents are not encrypted. User-triggered portable backups encrypt metadata and credentials with AES-GCM using a password-derived key.
- A key's action menu can export that key and its provider/account context as JSON. The main toolbar can export all maintained metadata and associated credentials as nested JSON. Exported JSON contains plaintext credentials and is written using owner-only permissions from file creation. Missing credentials appear as null. The existing encrypted backup remains available in Settings.
- Older service-level credentials and keys migrate into a default account. Legacy Keychain entries from previous builds are not read or removed.
- HTTP endpoints are permitted for local or trusted networks. The interface should make the plaintext transport risk clear.
- The app can register to launch at macOS login so its in-process check-in scheduler can run while the user session and Mac remain active. It does not run while the app is quit or the Mac is asleep.
- Sparkle checks a signed GitHub Releases appcast, verifies the appcast and update archive with an embedded Ed25519 public key, and asks before installing updates. Releases preserve the bundle identifier and local Application Support data.
- Portal sync reports observed New API / One API or Sub2API interface patterns and the data categories successfully read. This is interface evidence, not a guarantee that every deployment of a platform uses the same routes.
- Windows 10/11 x64 support is implemented independently in windows/. Cloud sync, API proxying, and key rotation remain out of scope. Other portal implementations can use discovered same-origin requests or optional endpoint and field mappings.

## Evidence on Hand

No specific relay provider, URL, API key, brand asset, or provider-specific API documentation was supplied. Do not fabricate provider data.

## Product Principles

- Keep credentials local and protect local files with owner-only permissions. Offer encrypted backups for user-controlled transfer.
- Make the relationship between each relay address and its keys explicit.
- Keep key values masked in the interface and read them for user-triggered copy, export, backup, or connection-test actions.
- Make connectivity results actionable without recording request credentials.
- Portal synchronization uses same-origin read-only GET endpoints. Manual or enabled daily check-in may issue a single check-in POST after reading the supported protocol's status, or click the site's check-in button. Session headers used for check-in stay in the account WebView memory.
