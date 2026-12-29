# Design

Status: phases 1 to 3 are built (approving, pairing, notifications, the inbox, environments, the Secure Enclave key),
in this app and in the [shipkey](https://github.com/chekusu/shipkey) issuer. Phases 4 and 5 (password managers, key
plans) are built in the app and in the shipkey provisioner, which reads 1Password and has no key agent yet; they have
not met a real vault. Every host below is an example.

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
issuer page /pair (a QR of its own address)        app                              issuer
                               -- scan or open --> GET /.well-known/shipkey.json --> name, RP ID
                                                   creates a device key (Secure Enclave, no prompt)
                                                   POST /devices/pair/options    --> challenge = hash(pair,
                                                                                     device key, device name, nonce)
                                                   signs with an approver key (passkey or this iPhone's key)
                                                   POST /devices/pair            --> verifies, stores the device
```

There is no pairing code: what authorises a device is the approver's signature, which names the device's key and
name. Where the app cannot ask for the issuer's passkey (the domain is not in this build), it opens the issuer's
`/pair#k=<device key>&n=<name>` page in the in-app system browser and the passkey signs there.

A paired device signs its own requests with the device key: ECDSA over the method, path, time and body hash, sent in
`x-shipkey-device`, `x-shipkey-time` and `x-shipkey-signature`. It can list what is waiting, register for
notifications and unpair itself. It cannot approve: that takes an approver key every time. An approver can remove
any device (`POST /devices/<id>/remove`, signed).

## Several people

An issuer may have members next to its owners (the issuer's README, "Several people"). It then says in the inbox which
of the two this phone's person is, and in each request whose it is, who has to approve it and whether its member has
confirmed it (`approval`). A member approves green and yellow for their own environments. On what an owner has to
approve, their button is Confirm (`POST /grants/<id>/confirm`, a passkey signature like an approval): the card stays
in the chat, waiting for an owner, and no longer counts as waiting for them. An owner's chat lists it from then on and
says who confirmed. A gateway the phone is not paired with does not say who its person is, so Approve is offered, and
turns into Confirm when the issuer answers `needs_owner`. The app only chooses the button; the issuer decides.

A member's phone lists no deploys, products or vaults: those are the owners'. Their inbox also
says how their requests of the last days ended (`decided`), since an owner decides on the owner's phone: the chat keeps
each as a decision, with who made it, or that nobody answered. An owner's phone keeps what was decided on it only,
and how a product request it saw waiting ended elsewhere (it asks the provisioner by the check code).

## Notifications and the inbox

- The issuer sends a push where it sends a mail today (grant requests of known environments, deploy approvals).
  A push names the request and holds no check code; its text is localised on the phone. Deploy approvals are time
  sensitive: CI waits minutes.
- `POST /app/inbox`, signed by the device key, lists the requests that would be mailed, with their check codes, and
  the paired devices. The same call registers the push token. A stranger's request is never listed: the owner scans
  the code its own session printed, as today.
- Tapping a notification opens the request. There is no approve button on the notification: the owner reads the
  request, then signs, in the foreground.
- Links in mails and QR codes are universal links (`applinks:`), so they open the app. A provisioner's product
  request link (`<base>/provision#<CODE>`) opens the gateway's chat on that request; one this phone does not find
  waiting there opens the provisioner's page in Safari. The issuer names `/provision` in its association only once an
  app that reads these links is in the App Store, since an older app would say it is not an approval link.
- The APNs key is the deployment's own. An issuer whose secrets its deploy pipeline cannot write takes it sealed to
  the issuer's configuration key (`GET /config-key.json`), as an ordinary reviewed setting.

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

## The provisioner's side of phases 4 and 5

The app's side is built against these endpoints (`Kit/Sources/ShipkeyKit/VaultClient.swift`, and the demo answers
them), and the shipkey provisioner answers them (`packages/provisioner`, "Password manager to gateway"). `<p>` is the provisioner's address, which the deployment names in
`/.well-known/shipkey.json` as `"provisioner"` (same host as the issuer, or the app ignores it).

| Endpoint | Authorised by | Does |
|---|---|---|
| `POST <p>/app/vault` | the device key (as `/app/inbox`; the provisioner checks it against the issuer's devices) | the state below |
| `POST <p>/vault/connect[/options]` | an approver's assertion | connects a vault, or changes its mapping |
| `POST <p>/vault/disconnect[/options]` | an approver's assertion | forgets the token, stops the sync |
| `POST <p>/keys/plans[/options]` | an approver's assertion | a new key plan |
| `POST <p>/keys/plans/<id>/remove[/options]` | an approver's assertion | ends a plan (the key stays) |

```
state    { configKey, providers: [{ id, name, secret, console, permissions, automated }],
           vault: null | { kind, name, items, canWrite, connectedAt, lastSync: { at, changed: [secret], failed: [{ secret, reason }] } },
           plans: [{ id, provider, keyName, secret, item, rotateDays, mode, status, detail, handoff, lastRotatedAt, nextRotationAt }] }
connect  { kind: "1password" | "bitwarden", name, items: [{ item, field, secret }], token? }
plan     { provider, keyName, item, rotateDays?, mode: "agent" | "manual", value? }
```

- **What is signed.** `/options` takes the same body as the action and binds all of it into the challenge, in the
  provisioner's existing form (`shipkey-provisioner:v1`, action, target, hash, nonce): for `vault-connect` the target
  is the vault's name and the hash covers kind, name, the items sorted by secret, and the hash of the sealed token;
  for `key-plan` the target is the provider and the hash covers every field of the plan and the hash of the sealed
  value. The action is then sent with the same body and the credential. A mapping names only secrets the gateway's
  provider list knows.
- **How a token gets there.** `token` (the service account's) and `value` (a key the owner made by hand) are sealed
  on the phone to `configKey`, in the format of the issuer's sealed settings, under the names `VAULT_TOKEN` and
  `KEY_VALUE`. The provisioner keeps the token sealed and opens it in memory for a sync; a `value` is opened once,
  written into the vault, and dropped. `token` is left out to change the mapping under the token already there.
- **How results come back.** The state carries the last sync (names of the secrets written, never a value) and each
  plan's status: `waiting` (the agent needs the owner: `handoff` is the page where the owner signs in), `creating`,
  `active`, `failed` (with `detail`). Not built: the provisioner asking the issuer to push when a sync wrote or failed
  and when a plan starts to wait.
- A service account that only reads cannot take plans: there is nowhere to store a new key.

## Server changes (in chekusu/shipkey)

| Change | Where | State |
|---|---|---|
| `GET /.well-known/apple-app-site-association` (`webcredentials`, `applinks`), app ids from configuration | issuer | built |
| `GET /.well-known/shipkey.json` | issuer | built |
| `devices` table, `POST /devices/pair[/options]`, remove, `GET /pair` | issuer | built |
| Push next to mail (APNs key as a secret or a sealed setting) | issuer | built |
| `POST /app/inbox`, `POST /app/unpair` | issuer | built |
| The same for product requests (the provisioner asks the issuer to send) | provisioner | design |
| Vault connection, mapping, scheduled sync into the gateway (1Password) | provisioner | built |
| Key plans: a pasted key stored and synced; the state machine a key agent drives | provisioner | built |
| The key agent itself (a browser session that creates a key at the provider) | outside the provisioner | design |

The existing approval endpoints did not change.

## When a passkey sheet fails

The sheet, and the password manager behind it, are other processes: the issuer sees a challenge asked for and never
used, and the app gets an error code. The app sends that code to the issuer the signature was for, and to no one else,
with its next request there: header `x-shipkey-signing`, for example `AuthorizationError 1001; after 2.4s, since last
3.2s, app 0` (the error and what is under it, how long the sheet was up, the time since the last sheet, the app's
state). Sheets that worked send nothing. It names no person, key or request, and shows in the issuer's request log.

## Not verified yet

- A push delivered end to end from a deployed issuer (the code path is tested against a stand-in for APNs).
- Reading and writing a real 1Password vault from the provisioner. The SDK's WASM core runs in a Worker (checked
  locally in workerd up to where 1Password refuses a made-up token).
- A third-party credential provider's assertion in a native app sets user verification and no cross-origin flag.
- A browser runtime that captures a value without showing it to the model.

## Phases

1. Approve: scan, the three request views, system passkey. Opened from mail links; no push yet.
2. Receive: pairing, push, inbox, environments and revocation.
3. Secure Enclave key as a second approver.
4. Vault connection and sync, with the guided service account.
5. Key plans with a browser agent.

## Self-hosted nodes

A node (shipkey `packages/node`) is the issuer and the gateway on the owner's machine, reachable only inside the
owner's Tailscale tailnet. `/.well-known/shipkey.json` says `"kind": "node"` and names a `pushRelay`.

- **Approver.** Apple's CDN cannot fetch a tailnet host's `apple-app-site-association`, so system passkeys never work
  in the app for a node. The Secure Enclave key does: `https://<node>/node/setup#<CODE>` (from `shipkey-node invite`)
  makes the app post the key's entry with the one-time code to `/node/approvers`, then pair, signing with that key.
- **Notifications.** The node holds no push key of the published app. The app registers its APNs token with the relay
  (`POST /v1/register`), gets an AES-GCM-sealed ticket, and sends `pushTicket` on `/app/inbox` instead of
  `pushToken`. A relayed notification carries `{"kind", "relay": true}` and no request id; tapping it opens the
  newest waiting request of that kind.
