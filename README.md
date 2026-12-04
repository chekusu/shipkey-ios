# shipkey for iOS

Approve what your cloud coding agents ask for, on your phone, with a passkey and Face ID.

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

**Status: design.** There is no app yet. The design is in [docs/design.md](docs/design.md).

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
