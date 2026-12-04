# Design

Status: design, nothing is built. Names of endpoints that do not exist yet are proposals for the
[shipkey](https://github.com/chekusu/shipkey) issuer and provisioner. Every host below is an example.

## What the app talks to

A shipkey deployment has three Workers under one relying-party domain (`issuer.example.com` here):

| Worker | Approves | Signature covers |
|---|---|---|
| issuer `/` | a cloud environment's grant | action, grant id, environment, manifest hash, one-time nonce |
| issuer `/deploy` | a CI deploy token for one commit | action, rule and its hash, repository, commit, nonce |
| provisioner `/provision/` | a product's gateway token | action, request id, plan hash, nonce |

All three verify a WebAuthn assertion against approver public keys kept in the deployment's configuration
(ES256 or Ed25519), check the origin (`https://<RP ID>`), the RP ID hash and the user-presence and
user-verification flags. Today the owner approves on web pages and is told by email.

## Signing

Two kinds of approver key, both producing the assertion the Workers already verify:

1. **A passkey from a password manager.** The app asks the system
   (`ASAuthorizationPlatformPublicKeyCredentialProvider`) for an assertion for the issuer's RP ID. iOS 17 and later
   offer passkeys from third-party credential providers (1Password, Bitwarden) and from Apple Passwords in the same
   sheet. A native assertion carries the origin `https://<RP ID>`, so a passkey registered on the web page works
   unchanged. iOS requires the app and the domain to name each other: the build lists the domain
   (`webcredentials:` in `Config/Local.xcconfig`) and the domain serves `/.well-known/apple-app-site-association`.
2. **A key in the Secure Enclave.** P-256, created on the device, usable only after Face ID
   (`.biometryCurrentSet`: enrolling another face invalidates it), never synced or exported. The app assembles the
   assertion itself (RP ID hash, flags, client data with the challenge and origin) and signs it. To the issuer it is
   one more ES256 approver. It is not tied to an associated domain, so it works with any issuer in any build.

### Passkeys and domains

iOS lets an app ask only for passkeys of domains compiled into it (and only if the domain names the app back). It
checks this before it shows the passkey sheet, so there is no sheet to search in for another domain's passkey; that
kind of search exists for passwords, not for passkeys. The app therefore signs in one of three ways:

| The issuer's domain is | Passkey from a password manager | Secure Enclave key |
|---|---|---|
| in this build's `SHIPKEY_ASSOCIATED_DOMAINS` | native passkey sheet | yes |
| any other domain | the issuer's own approval page, opened in the in-app system browser, where the passkey works as on the web | yes |

Someone who builds the app for their own issuer lists their own domain and gets the native sheet. A build published
for everyone lists only its publisher's domains; for every other issuer it opens the approval page, or uses the
Secure Enclave key. Nothing else has to be configured. A possible later addition, a shared relying party for
self-deployed issuers, is written down in [shared-front.md](shared-front.md).

Adding an approver stays what it is today: a reviewed change of the deployment's configuration. The app shows the
entry to add (credential id, public key) as text and as a QR code.

## Pairing

```
issuer page /pair (or `shipkey pair`)      app                               issuer
  shows a QR: issuer URL + one-time code
                               -- scan --> GET /.well-known/shipkey.json --> name, RP ID, gateway, public keys
                                           creates a device key (for the inbox)
                                           POST /devices/pair/options    --> challenge = hash(pair, code,
                                                                              device key, device name, nonce)
                                           signs with an approver key (Face ID)
                                           POST /devices/pair + push token --> verifies, stores the device
```

The code only keeps strangers off the pairing endpoint. What authorises a device is the approver's signature, which
names the device's key. A paired device can receive notifications and list what is waiting; it cannot approve
without an approver key.

## Notifications and the inbox

- The issuer sends a push where it sends a mail today (grant requests of known environments, deploy approvals,
  alerts). A push holds what the mail holds and no check code. Deploy approvals are time sensitive: CI waits minutes.
- `POST /app/inbox`, authenticated by the device key, lists the requests that would be mailed, with their check
  codes. A stranger's request is never listed: the owner scans the code its own session printed, as today.
- Tapping a notification opens the request. There is no approve button on the notification: the owner reads the
  request, then signs, in the foreground.
- Links in mails and QR codes are universal links (`applinks:`), so they open the app.

## Password manager to gateway

iOS gives an app no way to read another password manager's items, so syncing runs on the server.

- The provisioner holds a **service account token** of the owner's vault (1Password service account; Bitwarden
  Secrets Manager machine account) as a Worker secret, and a **mapping**: vault item to gateway secret name.
- On a schedule it compares item versions, reads what changed and writes it into the gateway Worker's secrets. Values
  are not stored or logged. It only writes names the gateway's provider list knows, and only into the gateway.
- Connecting a vault and changing the mapping are approved with a signature over the vault and the mapping's hash.
  A changed value under an approved mapping syncs by itself and is reported by a push.

### When there is no service account

1Password has no API by which another app could create a service account, and a service account's vaults and
permissions cannot be changed later. The app therefore guides the owner through 1Password's own page:

1. It opens the page in the system's in-app browser (`SFSafariViewController`), not in a web view of its own: the
   owner's sign-in, passkey and autofill work there, and the app cannot read the page.
2. A checklist stays on screen: create a vault for the gateway (a service account cannot be given the built-in
   personal vault), create the service account with read access to it, plus write access if keys are to be created
   automatically (below), copy the token.
3. Back in the app, the owner pastes the token (system paste button). The app sends it once to the provisioner,
   sealed to the provisioner's public key, with the signed approval. It is not kept on the phone.

## Automating provider keys

The goal: the owner picks a provider in the app, and the rest happens: a key is created at the provider, stored in
the vault, synced to the gateway, and agents use it through short-lived tokens without ever holding it.

```
app: "add OpenAI"  -- signed plan --> provisioner
                                        | starts a browser agent (optional integration, the owner's own account)
                                        v
                                   cloud browser: provider console -> create key (named, least privilege)
                                        | sign-in, 2FA, CAPTCHA: handed to the owner's phone
                                        v
                                   value captured by the runtime, sealed to the provisioner
provisioner: writes the new key into the vault with the service account (write access)
             the scheduled sync then carries it from the vault into the gateway, as for any changed item
             makes one test call through the gateway
             on rotation: has the old key deleted at the provider once the new one works
issuer:      the manifest names the provider -> environments ask again -> owner approves in the app
agents:      get gateway tokens (hours), never the provider key
```

- **One way into the gateway.** A key the agent created is stored in the vault first; the gateway gets it from the
  vault through the same sync as a key the owner changed by hand. The vault stays the only original.
- **The service account is never created by an agent.** Its token reads and writes the whole vault, so the owner
  creates it (above). The browser agent only creates keys at providers.
- **The plan is what is signed**: provider, key name, permissions asked for, vault item, gateway secret name,
  rotation interval. Rotations under the same plan need no new signature; each one is reported.
- **Recipes** come from shipkey's provider registry (what to create, which permissions the project needs). Where a
  provider has a management API, the provisioner calls it instead of driving a browser, as shipkey's rotators do.
- **The value should not pass through a model.** The capture step is done by the browser runtime (read the field,
  seal, post to the provisioner); the agent is told only that it succeeded. A runtime that cannot do this is used
  only after the owner is told the agent sees the value.
- **Always optional.** Without a browser-agent account, the owner creates the key by hand with the same guide and
  pastes it; everything after "value captured" is the same.
- The integration is a client of a public API with the owner's own account. No endpoint, key or account of any
  operator is in this repository.

## Server changes (in chekusu/shipkey)

| Change | Where |
|---|---|
| `GET /.well-known/apple-app-site-association` (`webcredentials`, `applinks`), app ids from configuration | issuer |
| `GET /.well-known/shipkey.json` | issuer |
| `devices` table, `POST /devices/pair[/options]`, unpair | issuer |
| Push next to mail (APNs key as a Worker secret; the provisioner asks the issuer to send) | issuer |
| `POST /app/inbox` | issuer, provisioner |
| Optional `kind` per approver (passkey or device key, for the audit log) | issuer, provisioner |
| Vault connection, mapping, scheduled sync into the gateway | provisioner |
| Key plans: create, capture, store, verify, rotate | provisioner |

The existing approval endpoints do not change.

## Not verified yet

- Sending to APNs (HTTP/2) from a Worker.
- Running the 1Password SDK (a WASM core, documented for Node.js) in a Worker; otherwise the sync runs in a
  container next to the provisioner.
- A third-party credential provider's assertion in a native app sets user verification and no cross-origin flag.
- A browser runtime that captures a value without showing it to the model.

## Phases

1. Approve: scan, the three request views, system passkey. Opened from mail links; no push yet.
2. Receive: pairing, push, inbox, environments and revocation.
3. Secure Enclave key as a second approver.
4. Vault connection and sync, with the guided service account.
5. Key plans with a browser agent.
