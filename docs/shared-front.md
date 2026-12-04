# A shared front for self-deployed issuers

Status: written down, not planned. Nothing here is built and nothing else in this repository depends on it.

## The idea

Someone deploys the three shipkey Workers into **their own** Cloudflare account with one tap. Their provider keys,
their vault's service account token, their approvers and their signing keys stay there. A publisher of the app
additionally runs a small **front** on a domain of its own (`front.example.com` here) that every such deployment may
use, so that the owner needs no domain and a published build can show the native passkey sheet.

```
owner's Cloudflare account                         publisher's domain (front.example.com)
  issuer, gateway, provisioner                       passkey relying party + approval page (publisher's code)
  provider keys, service account token               push relay
  approver public keys, signature verification       apple-app-site-association for the published app
        ^                    ^
        |  model calls       |  approvals: the app or the page signs with a passkey for front.example.com
      agents                 |  and posts the assertion straight to the owner's issuer, which verifies it
```

## What may be on the shared domain, and what may not

1. **No traffic through it.** A host name under the publisher's domain can reach a Worker in another account only
   through a Worker of the publisher, which would then see prompts, tokens and grant requests. Model calls and the
   issuer's API go straight to the owner's own Worker address. (To verify against Cloudflare before building.)
2. **Only the publisher's code.** A passkey can be asked for by any page under its relying-party domain. A subdomain
   that runs an owner's code (`alice.front.example.com`) could ask for another owner's passkey, and for the
   publisher's. So there are no per-owner subdomains that serve owner-controlled content.
3. **The front holds no secret.** No provider key, no token, no signing key. It serves a page and relays pushes.

## What the front is trusted with

It cannot forge an approval: the owner's issuer verifies every signature against the owner's public keys. It can,
if it is compromised, show one thing and have the owner sign another, for example approve an attacker's request while
the owner believes it is their own. That is the trust the owner already places in the app itself, and it needs an
active attack on a present user, once per signature.

Reducing it:

- The owner's issuer derives the challenge; the app shows the request it fetched from the issuer itself, not from
  the front.
- The issuer's address and public keys are pinned on the phone when it is paired (the QR code comes from the owner's
  own deployment). The app never asks the front where an owner's issuer is.
- A push says only that something waits. The app fetches what from the owner's issuer.
- The Secure Enclave key is not tied to any domain and talks to the owner's issuer only. An owner who wants no trust
  in the front uses it, and approvals keep working when the front is down.

## Deploying and updating

- The owner's Cloudflare authorisation never passes through a server of the publisher: the app calls Cloudflare
  itself, or the owner uses Cloudflare's own deploy button on the public repository.
- An update is a pinned release that the owner approves with a passkey (the issuer's deploy approval). Nothing
  updates by itself: otherwise one release could change every owner's Workers.

## Issuer changes this would need

- Accept an approver whose passkey belongs to the front's relying party (relying party and origin per approver).
- Allow the front's origin to call the approval endpoints (CORS), and nothing else.
- A push registration that names a relay instead of holding a push key.

## Compared with hosting

Hosting other people's keys in one gateway makes its operator the custodian of every key and the reader of every
request, and one isolation bug away from spending one owner's key for another. With a shared front the worst case
of a compromise is a wrongly signed approval for one owner at a time, not every key at once.
