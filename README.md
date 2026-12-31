# shipkey for iOS

Approve what your cloud coding agents ask for, on your phone, with a passkey and Face ID.

<a href="https://apps.apple.com/app/id6842984376"><img src="docs/assets/app-store-badge.svg" alt="Download on the App Store" height="48"></a>

This app is the phone side of a [shipkey](https://github.com/chekusu/shipkey) deployment that you run yourself
(the issuer, the gateway and the provisioner are Cloudflare Workers in your own account). It replaces the approval web
pages and the approval emails:

- **Pair** with your issuer by scanning a QR code.
- **Approve or reject** grant requests, deploy approvals and product tokens. Every approval is a signature over exactly
  what is approved, made with a passkey from your password manager (1Password, Bitwarden, Apple Passwords) or with a
  key that lives in this iPhone's Secure Enclave and needs Face ID.
- **Connect your password manager to your gateway**, so provider keys kept in a vault reach the gateway by themselves.
- **Automate provider keys**: an agent creates a key at the provider, stores it in your vault, and the gateway starts
  using it; your agents only ever get short-lived tokens.

**Status: phases 1 to 3 of 5.** The app opens an approval link (scanned, pasted, typed or tapped), shows the grant
request or the deploy approval as the issuer describes it, and signs the decision with a system passkey or with a key
made in this iPhone's Secure Enclave. Paired with an issuer, it is notified of new requests, lists what waits, lists
and revokes environments and manages the paired devices. The screens that connect a password manager and plan
provider keys are there too, and the shipkey provisioner answers them for 1Password; a key agent does not exist yet:
[docs/design.md](docs/design.md).

![The home screen, a grant request, its approval and a deploy approval, in demo mode](docs/screens/phase1.png)

## Build it

You need Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen generate
open Shipkey.xcodeproj        # run the Shipkey scheme in a simulator
(cd Kit && swift test)        # the issuer client, without a simulator
```

It builds as it is. To see every screen without an issuer, add the launch argument `-demo`: made-up requests from an
issuer that does not exist, nothing sent, nothing signed. A build that sets `SHIPKEY_DEMO` to the host of a
[demo issuer](https://github.com/chekusu/shipkey/tree/main/packages/demo) offers "Try the demo gateway" on its first
screen instead: the app pairs with it like with any gateway, and asks for no passkey there.

For your own issuer, copy [Config/Example.xcconfig](Config/Example.xcconfig) to `Config/Local.xcconfig`, set your
team, a bundle identifier and your issuer's domain, and set `APPLE_APP_IDS` on the issuer to
`<team id>.<bundle identifier>`. That is what lets the system offer your passkey inside the app. Without it the app
still works: it opens the issuer's own approval page in the in-app browser.

Notifications need the Push Notifications capability on your app id and an APNs key of your team on the issuer
(`APNS_KEY`, `APNS_KEY_ID`; the issuer's README, "Paired devices"). With `-demo -demo-paired` the app starts as a
paired device, to see the inbox without an issuer. `-demo-screen grant` (or `deploy`, `pair`, `issuer`, `scan`, `keys`, `vault`,
`key`) opens the demo on that screen, `-demo-slow` holds every answer for 8 seconds to show the screens while they load,
and `-demo-vault` starts it with a vault connected. `-demo-member` and
`-demo-owner` show a gateway of several people, as a member and as an owner of it see it: that is how screenshots of
every screen are taken.

## A self-hosted node

A [shipkey node](https://github.com/chekusu/shipkey/tree/main/packages/node) runs the issuer and the gateway on your
own machine inside your Tailscale tailnet. With this iPhone on the same tailnet, run `shipkey-node invite` on the node
and scan or open the link it prints: the app adds this iPhone's Secure Enclave key to the node's approvers and pairs
with it, in one step. Notifications come through the push relay the node names: the app trades its push token for an
opaque ticket there and gives the node only the ticket, and a notification says only that something waits.

## What is where

- `Kit/`: links, wire formats and the issuer client, as a Swift package with tests. No UI, no storage.
- `App/`: the SwiftUI app. `PasskeySigner.swift` is the only place a signature is asked for;
  `Views/ApprovalScreen.swift` is the only place a decision is sent.
- `Config/`: build settings. `project.yml`: the XcodeGen project.

## Why it is open source

The app signs approvals that hand out credentials. You should be able to read what it signs, what it sends and to
whom, and build it yourself.

## This repository holds no deployment

Nothing here knows anyone's issuer, domains, accounts, approvers or team: not ours either.

- Everything a deployment owns is learned at pairing time from the issuer (`/.well-known/shipkey.json`) and stays on
  the device.
- What a build needs (bundle identifier, Apple team, associated domains) comes from `Config/Local.xcconfig`, which is
  not committed. Copy [Config/Example.xcconfig](Config/Example.xcconfig).
- Examples in code, tests and documents use `example.com`.
- `scripts/check-hygiene.py` runs on every pull request and fails on host names outside its short allowlist, on
  account-shaped identifiers and on anything that looks like a key or a token.

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
