# CloudOTP — iOS 2FA Authenticator with iCloud Sync & E2EE Backup

[简体中文](README.md) | **English**

**CloudOTP** is a native iOS / iPadOS two-factor authentication (2FA) app built with **SwiftUI, SwiftData, CloudKit, and CryptoKit**, combining seamless multi-device cloud sync with zero-knowledge encrypted backups.

---

## Key Features

1. **Standard TOTP & HOTP Cryptography Engine**
   - Full **RFC 6238 (TOTP)** and **RFC 4226 (HOTP)** compliance supporting `SHA1`, `SHA256`, and `SHA512`, 6/7/8-digit tokens, and custom refresh periods (15s / 30s / 60s).
   - Smooth 60fps circular countdown ring, **next-code preview** when less than 7 seconds remain, one-tap copy with **automatic 30-second clipboard expiration**, and adaptive **iPhone card stack / iPad 2-column grid** layouts.
   - Smart brand color & icon recognition for 20+ popular services, folder tags, pinned favorites, and instant search.

2. **Dual iCloud Engine: CloudKit Live Sync + iCloud Drive Encrypted Backups**
   - **CloudKit Real-Time Sync**: Automatically syncs changes across iPhones and iPads signed into the same Apple ID via a private CloudKit database, with offline local fallback and idempotent deduplication.
   - **iCloud Drive Encrypted Snapshots (`.cloudotp`)**: Supports one-tap manual snapshots and **automatic rolling backups on account changes** (retaining the latest 10 auto-snapshots), encrypted with `PBKDF2-HMAC-SHA256 (120,000 iterations) + AES-256-GCM`.

3. **Biometric App Lock & Zero-Knowledge Master Password E2EE**
   - **Face ID / Touch ID / Passcode App Lock** with configurable auto-lock timeouts.
   - **App Switcher privacy blur shield** and **Hide Codes by Default (`••• •••`)** anti-shoulder-surfing mode.
   - Optional **Zero-Knowledge Master Password Vault**: Encrypts all synced secrets exclusively with your PBKDF2-derived master key so not even cloud storage providers can read your seeds.

4. **QR Code Scanner & Cross-Platform Migration**
   - Live `AVFoundation` camera scanner, **Photo Library QR detection** (`CoreImage` + `Vision` dual engine), and `otpauth://` URL scheme deep-link import.
   - Compatible with **Google Authenticator batch transfer QR codes (`otpauth-migration://` Protobuf encode & decode)**, **2FAS backups (`.2fas` plain and password-encrypted)**, **standard `otpauth://` URI lists**, and **`.cloudotp` encrypted backups**.
   - **Bilingual UI (English & Simplified Chinese)**: Automatically follows iOS system language or switches live inside **Security & Settings -> App Language**.

---

## Project Structure

```text
CloudOTP/
├── CloudOTP.xcodeproj                 # Xcode project (CloudOTP & CloudOTPTests)
├── CloudOTP/
│   ├── App/                           # App entry, TabView navigation & URL/File open handlers
│   ├── Crypto/                        # Base32, RFC 6238/4226 generator, AES-GCM vault & master key manager
│   ├── Models/                        # CloudKit-compatible SwiftData @Model & transfer payloads
│   ├── Services/                      # CloudKit sync, iCloud Drive backup, URI/Protobuf/2FAS codecs, App Lock
│   ├── Views/                         # SwiftUI views (Cards, Scanner, iCloud Backup Center, Security Settings)
│   ├── Utilities/                     # Brand catalog, LocalizationManager, QR detector, expiring clipboard
│   ├── Resources/                     # Assets.xcassets, Localizable.xcstrings & InfoPlist.xcstrings
│   ├── Info.plist                     # Permissions, URL schemes & .cloudotp UTType declarations
│   └── CloudOTP.entitlements          # CloudKit & iCloud Documents container entitlements
└── CloudOTPTests/
    └── CloudOTPTests.swift            # IETF RFC vectors, E2EE backup, migration & localization unit tests
```

---

## Getting Started in Xcode

1. Open `CloudOTP/CloudOTP.xcodeproj` in Xcode.
2. **Run on Simulator**: Select any iPhone or iPad Simulator and press `⌘R` (gracefully runs in local persistent database + encrypted file backup mode when iCloud entitlements or Apple ID sign-in are unavailable).
3. **Enable CloudKit & iCloud Drive on Physical Devices**:
   - Select `CloudOTP` project -> `Targets -> CloudOTP -> Signing & Capabilities`.
   - Choose your Apple Developer **Team** and set a unique **Bundle Identifier** (e.g., `com.yourname.cloudotp`).
   - Verify **CloudKit** and **iCloud Documents** are checked under the `iCloud` capability with container `iCloud.<your-bundle-id>`.
4. **Run Unit Tests**: Press `⌘U` or run:
   ```bash
   xcodebuild test -project ~/Desktop/CloudOTP/CloudOTP.xcodeproj -scheme CloudOTP -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
   ```
