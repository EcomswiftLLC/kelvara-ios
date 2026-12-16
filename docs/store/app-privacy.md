# Kelvara: App Privacy answers (App Store Connect, "App Privacy")

These answers describe the shipped build: no analytics of our own, no account, photos processed on the device and never
uploaded, and ads from Google AdMob (Google Mobile Ads SDK and User Messaging Platform) with the App Tracking
Transparency prompt.

## Privacy manifest

`Sources/Resources/PrivacyInfo.xcprivacy` covers the app's own code only: `NSPrivacyTracking` is false, there are no
collected data types, and the one required-reason API is UserDefaults (CA92.1). The two Google SDKs ship their own
privacy manifests (Google Mobile Ads since 11.2.0), which declare what they collect. The app manifest must not mark a
data type as used for tracking while `NSPrivacyTracking` is false.

The App Privacy answers below are separate from the manifest: Apple counts what a third-party SDK collects as
collected by the app, so they must be filled in.

## Data collection

"Do you or your third-party partners collect data from this app?" Yes.

| Data type | Collected | Linked to the user | Used to track | Purposes |
|---|---|---|---|---|
| Identifiers: Device ID | Yes | Yes | **Yes** | Third-Party Advertising, Analytics |
| Usage Data: Advertising Data | Yes | Yes | **Yes** | Third-Party Advertising |
| Usage Data: Product Interaction | Yes | Yes | No | Third-Party Advertising |
| Diagnostics: Performance Data | Yes | Yes | No | Third-Party Advertising, Analytics |
| Location: Coarse Location | Yes | No | No | Third-Party Advertising |
| Diagnostics: Crash Data | Yes | No | No | Analytics |

Everything else: **No**. In particular **Photos or Videos: No** (photos are opened through the photo picker or Files,
processed on the device and saved only where the person chooses) and **Precise Location: No** (a location stored in a
photo is shown, kept or removed on the device).

Check the table against Google's current page before filling in the form:
https://developers.google.com/admob/ios/privacy/data-disclosure

## Tracking

"Does this app use data for tracking?" **Yes**: Device ID and Advertising Data (the advertising identifier, only if the
person allows tracking) are used by Google's SDK for third-party advertising. The app shows the tracking prompt after the
consent step, and `NSUserTrackingUsageDescription` must stay in Info.plist.

Privacy Policy URL: https://ecomswiftllc.github.io/kelvara/privacy/
