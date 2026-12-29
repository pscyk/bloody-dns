# bloody-dns

**Bloody DNS** is a macOS utility built with [Blood’s native desktop UI](https://github.com/anomalyco/blood/tree/v0.0.22/pkg/ui).

Set one list of plain DNS servers across Wi-Fi, USB adapters, Ethernet and other eligible Mac connections. Switching Wi-Fi networks keeps the same settings. The Mac retains them after Bloody DNS quits.

Bloody DNS accepts any provider's IPv4 and IPv6 addresses, including a local resolver. No account or subscription is required. The app starts with no provider selected on a fresh install.

[Download the latest release](https://github.com/pscyk/bloody-dns/releases/latest) · [Permissions guide](#install-from-a-disk-image)

## Install from a disk image

The `arm64` release is for Apple silicon on macOS 15 or later. Compare the disk image’s SHA-256 digest with the one supplied by a trusted source. For example, place both release files in the same directory and run `shasum -a 256 -c bloody-dns-0.2.2-arm64.dmg.sha256` there.

1. Open the DMG, quit any older copy and drag **Bloody DNS** onto **Applications**. Eject the image. Open the app from Applications.
2. The local build has an ad hoc signature and no Apple notarization. If you trust and verified the build and the alert only says macOS cannot verify it, try opening once. Then visit **System Settings → Privacy & Security**, scroll to Security, find Bloody DNS and choose **Open Anyway** if available. Confirm the app name. Stop if macOS reports malware or a damaged file. [Apple’s guidance](https://support.apple.com/en-us/102445)
3. Review the affected connections before applying or restoring. Authenticate in the macOS prompt if requested. Tests against a local server may also prompt for [Local Network access](https://support.apple.com/guide/mac-help/mchla4f49138/mac). Allow it only if needed. A previous denial can be changed under **System Settings → Privacy & Security → Local Network**.

You can also download and open the [offline permissions guide](Packaging/Permissions.html) in a browser. Select **Permissions** inside the app for help after installation.

## Use it

1. Enter IP addresses in order, separated by commas, spaces or newlines. You can also choose **Load list** to copy an existing configuration, load a saved list or use the [AdGuard DNS preset](https://adguard-dns.io/en/public-dns.html).
2. Choose **Test servers** to check for valid replies to an example.com lookup. This sends a direct UDP query on port 53 to each address. Unanswered queries are retried once. The result only describes that test. A network can intercept DNS, and some servers block this test domain.
3. Review the **Connections** list. **Apply to all** asks for confirmation before updating every listed service in every configured macOS network location. macOS may ask for administrator approval. This affects all users of that Mac. If the connection list or its DNS settings change during review, refresh and review the updated list before trying again.
4. Use **Restore previous DNS** to return each connection to its original manual server list or automatic DNS. Changes made outside Bloody DNS are preserved on restore. If you reapply after an external change, that new configuration becomes the restore point for the affected connection.

**Save list** saves a named list locally. To delete one, choose **Load list → Remove**. The menu bar icon reopens the window. Press Command-Q to quit. Keep the app running to see when a new adapter or an external change needs review. Reapply for newly created services. Joining another Wi-Fi network on the same service requires no action.

## Limits and recovery

- Plain DNS is unencrypted. Enter up to eight unique IP addresses, without URLs, hostnames, ports or interface suffixes such as `%en0`. A hostname's IP may change over time.
- VPNs, managed DNS policies and apps with their own resolvers can take priority. The **System DNS** line shows the macOS global resolver snapshot. Individual domains may use other resolvers. Bloody DNS skips VPNs, hidden interfaces and services with DNS disabled.
- A local server may only work on one network. If a captive portal or private name stops working, use **Restore previous DNS**. In an emergency, open **System Settings → Network**, select a connection, open **Details → DNS** and remove the added addresses or put back your previous ones.
- Favorites are stored in the current user's app preferences. The restore journal is in `~/Library/Application Support/Bloody DNS/plain-dns.json`. Restore from the same Mac account before deleting the app or journal. The app has no telemetry, background helper or DNS proxy.

On first launch, Bloody DNS imports existing RoamDNS favorites. It can restore a legacy backup until it writes its own journal. Quit the older app before making changes and use one version consistently to avoid conflicting backups.

## Build from source

Tested on Apple silicon with macOS 26.4.1, Apple Command Line Tools with Swift 6.3.1, and [Blood 0.0.22](https://github.com/anomalyco/blood/releases/tag/v0.0.22). The deployment target is macOS 15. The first build fetches the Blood UI packages pinned in `Core/package.lock`.

```sh
./build.sh
open ".build/Bloody DNS.app"
```

The script runs Blood tests, type checking and lint, builds the Blood dynamic library, runs the Swift tests, generates the icon and signs the local app ad hoc. The default tests read the local network inventory and stage changes only in a temporary preferences file. They never activate settings or request authorization. Use `./build.sh --isolated` to skip the read-only system inventory check. Run `./build.sh --live` to also query the two public AdGuard IPv4 addresses. A blocked UDP connection can cause that optional test to fail.

The resulting app can run without the compiler. For public binary distribution, use a Developer ID certificate and notarize the release. This repository contains neither signing credentials nor a notarized build.

## Build a DMG

On macOS with [uv](https://docs.astral.sh/uv/) available, run `./release.sh`. This builds and tests the app, creates a drag-and-drop DMG with a Finder layout, mounts the finished image read-only and verifies its app and Applications shortcut. It writes the image and SHA-256 file to `.build/release/`. Use `./release.sh --package-only` to package an already tested local build. Packaging dependencies are isolated in `.build/dmg-env/`.

## Implementation

- `Core/main.blood` runs the window and event loop, dispatches user actions and requests system operations. `Core/view.blood` and `Core/pages.blood` draw all screens with Blood’s `pkg/ui`. They include the address field, saved lists, connection inventory, test results and confirmation screens.
- `Core/lib.blood`, `journal.blood` and `probe.blood` handle IP validation and ordering, service coverage, restore decisions, crash recovery and DNS packets.
- `Core/mac.m` supplies the macOS status item and network change notifications. `Core/ip.c` calls the system IP parser. `Sources/` contains the Swift launcher and bindings for preferences, UDP, [SystemConfiguration](https://developer.apple.com/documentation/systemconfiguration/scpreferences-ft8) and authorization. The OS owns its administrator prompt.
- `Tests/` exercises the native bridge and checks staged changes with a synthetic Wi-Fi connection, a wired connection and a VPN. Blood tests also cover input, list management, confirmation and journal recovery.
- `Notices/` contains the Blood license and bundled dependency notices.
