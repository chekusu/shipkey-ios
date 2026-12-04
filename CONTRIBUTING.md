# Contributing

## Keep deployments out

This is a public repository for an app that handles approvals. Do not commit, in any file (code, tests, fixtures,
screenshots, documents, commit messages):

- real host names of an issuer, gateway or any other deployment (use `issuer.example.com`, `gateway.example.com`);
- account, zone, Worker, database or team identifiers; bundle identifiers of a published app;
- approver credential ids or public keys, environment names, check codes, grant ids taken from a real deployment;
- email addresses of real people, IP addresses of real machines;
- keys, tokens, certificates, provisioning profiles, `.p8` files, `Local.xcconfig`.

Run `scripts/check-hygiene.sh` before you push; CI runs it too. If it stops something that is fine (a new public
documentation host, say), add the host to the allowlist in the script in the same pull request and say why.

## Pull requests

One topic per pull request. Say what you changed, what you did not, and how to check it.
