# Signing key

`kings signing-key` manages the Ed25519 keys that sign app releases: it generates a key pair,
keeps the private key in the Keychain, prints the public key to embed in the app, sends the private
key to a GitHub Actions secret and helps you back it up.

#### Index

- [Why a signature, not only a checksum](#why-a-signature-not-only-a-checksum)
- [Commands](#commands)
- [The flow](#the-flow)
- [Switching to the reserve](#switching-to-the-reserve)
- [Key format](#key-format)
- [Security](#security)
- [Requirements](#requirements)

## Why a signature, not only a checksum

| | SHA-256 | Ed25519 |
|---|---|---|
| What it is | A fingerprint of the file | A signature of the file, made with a private key |
| Proves | The download is the file that was published (no corruption) | The file was produced by whoever holds the private key |
| Who can fake it | Anyone who can replace the file can replace its checksum next to it | Only the holder of the private key; the app checks it with the public key it carries |

A checksum published next to a release protects against a broken download. It does not protect
against a replaced release, because the attacker replaces both. The signature does: the app has the
public key inside, so a file the private key didn't sign is rejected.

## Commands

| Command | What it does |
|---|---|
| `kings signing-key create <name> [--repo <owner/repo>] [--secret <NAME>] [--yes]` | Generates one key pair, stores the private key in the Keychain and prints only the public key. Refuses a name that already has a key, never overwrites. With `--repo` it also publishes |
| `kings signing-key show <name>` | Prints the public key, derived from the stored private key |
| `kings signing-key publish <name> --repo <owner/repo> [--secret <NAME>] [--yes]` | Sends the private key to a GitHub Actions secret (default `RELEASE_SIGNING_KEY`). If the secret already exists it asks first, since replacing it changes which key signs the next releases; without a terminal it refuses unless `--yes` |
| `kings signing-key backup <name>` | Copies the private key to the clipboard so you paste it in a password manager, waits for Enter, then clears the clipboard if it still holds the key. Needs a terminal |

A name is lowercase letters and digits joined by single dashes (`my-app`, `my-app-reserve`). It maps
to the Keychain account `SIGNING_KEY_MY_APP` (service `kings`), so two valid names never share an account.

## The flow

One key pair per name. The active key and the reserve are two names.

1. **Create the active key** and publish it:

   ```bash
   kings signing-key create my-app --repo owner/my-app
   ```

   The public key is printed. The private key is now in the Keychain and in the repository's
   `RELEASE_SIGNING_KEY` secret, which the release workflow reads to sign.

2. **Create a reserve** under another name. Don't publish it:

   ```bash
   kings signing-key create my-app-reserve
   ```

3. **Embed both public keys in the app** (`kings signing-key show my-app`, `show my-app-reserve`).
   The app accepts a release signed by either. This must ship before the reserve is ever needed:
   an app that doesn't know the reserve's public key rejects what the reserve signs.
4. **Back up both private keys** in a password manager, each with its own run:

   ```bash
   kings signing-key backup my-app
   kings signing-key backup my-app-reserve
   ```

   The Keychain is one machine; the backup is what survives losing it.

**When to rotate**: when the active key leaks or is lost, not on a calendar. A scheduled rotation
only adds a risk (an app that missed the new public key) without fixing anything.

## Switching to the reserve

```bash
kings signing-key publish my-app-reserve --repo owner/my-app
```

It replaces the secret, so the next releases are signed by the reserve; it asks to confirm because
of that (`--yes` to skip it). Then create a new reserve (`kings signing-key create my-app-reserve-2`)
and ship its public key in the next release.

If the old key **leaked**, that release must also drop its public key. Until a user updates to it, their
app still accepts what the leaked key signs, so publish it right away. A key that was only lost can stay.

Apps that only know the old public key can't verify what the reserve signs: they must be
**reinstalled by hand**, because they can't trust an update the old key didn't sign. That is also
why both public keys go into the app from the first release.

## Key format

Same format the consumer reads:

| Key | Format |
|---|---|
| Private | Base64 of the raw 32-byte seed: 44 characters, one line |
| Public | Base64 of the raw 32-byte public key: 44 characters |

The command builds them from `openssl genpkey -algorithm ed25519 -outform DER` and
`openssl pkey -pubout -outform DER` (the seed is the last 32 bytes of the first, the public key the
last 32 of the second) and checks the lengths, so a failing openssl never ends in a half key.

## Security

- The private key is never printed. Only `show` and `create` print, and they print the public key.
- It is never in a process argument (visible to `ps`): the Keychain write goes through
  `security -i`, which reads the command from stdin, and the GitHub secret through `gh secret set`
  reading stdin. See `secret_add_stdin` in [`Scripts/Core/secrets.sh`](../../Core/secrets.sh).
- It is never left in a file: it lives in memory, in the Keychain and in the pipes between commands.
- The Keychain write never replaces an entry, and is read back to confirm it stored the key.
- `backup` leaves the clipboard empty, unless you copied something else meanwhile.

## Requirements

- An `openssl` with Ed25519. macOS's built-in `/usr/bin/openssl` is LibreSSL and may lack it:
  `brew install openssl@3`. The command looks in the `PATH` first, then in Homebrew's prefix and its `openssl@3`.
- `gh`, logged in with access to the repository's secrets (`publish`, `--repo`).
- `xxd` and `base64` (macOS has both); `pbcopy` and `pbpaste` for `backup`.
