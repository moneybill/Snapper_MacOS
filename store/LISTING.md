# App Store listing

Text for App Store Connect. Each block goes in the field that its heading names; the number is Apple's limit.

## Name (30)

```
Snapper: Screen Capture
```

## Subtitle (30)

```
Screenshots, video and markup
```

## Promotional text (170)

```
Capture your whole screen or just the part you want, as a picture or a video. Draw on it, add text, then copy it or save it. All from your menu bar.
```

## Description (4000)

```
Snapper lives in your menu bar and captures your screen in a couple of clicks, as a picture or as a video.

PICTURES
• Capture the whole screen, or drag out just the area you want
• Every capture opens right away in a simple editor
• Draw with the pen in any color
• Add text in any color and a range of sizes, then move it or change it
• Zoom in for detail work, or fit the whole picture in the window
• Right-click or press Command-C to copy the picture, markup included
• Your original is always kept: markup is saved as a separate copy

VIDEO
• Record the whole screen or an area you choose
• A three-second countdown gives you time to get ready
• A small bar shows the time and a Stop button, and is left out of the video
• Recordings are saved as MP4 and open for playback when you stop

YOURS
• Captures are ordinary PNG and MP4 files, in a folder you choose
• Completely free, with every feature included
• If you like it, you can leave an optional tip. It unlocks nothing
• No account, no ads and no tracking: your captures stay on your Mac
• Snapper can launch at startup, so it's there when you need it

Snapper needs your permission to record the screen, which macOS asks for the first time you capture. Videos are recorded without sound.
```

## Keywords (100)

```
screenshot,recorder,record,annotate,snip,grab,area,draw,text,editor,mp4,png,menu bar,image,crop
```

## Other fields

| Field | Value |
|---|---|
| Bundle ID | `com.raineystreetsoftware.snapper` |
| SKU | `snapper-macos` (only you see it) |
| Primary category | Productivity |
| Secondary category | Utilities |
| Copyright | 2027 Rainey Street Software |
| Support URL | https://moneybill.github.io/Snapper_MacOS/ (`docs/index.html`) |
| Privacy policy URL | https://moneybill.github.io/Snapper_MacOS/privacy-policy.html (`docs/privacy-policy.html`, with the words of `PRIVACY_POLICY.md`) |
| App Privacy | Data Not Collected |
| Age rating | None of the listed content: 4+ |
| Encryption | None beyond what's exempt (already declared in `Info.plist`) |
| Price | Free |

## In-app purchase

Create this under the app's In-App Purchases, and submit it together with the first version. It needs the Paid Apps
agreement, though the app is free.

| Field | Value |
|---|---|
| Type | Consumable |
| Reference name | Coffee tip |
| Product ID | `com.raineystreetsoftware.snapper.coffee` (it must match `Tips.swift`, and can't be changed or reused) |
| Price | $2.99 |
| Review picture | `in-app-purchase.png` |

Display name (30):

```
Buy us a Coffee
```

Description (45):

```
A tip to say thanks. It unlocks nothing.
```

## Review notes (4000)

```
Snapper is a menu bar app. It has no window at launch, and a Dock icon only while a capture is open: look for its icon, a camera in a viewfinder, at the right of the menu bar. No account is needed.

To try it:
1. Click the icon and choose Capture Screen. macOS asks for permission to record the screen. Turn Snapper on in System Settings > Privacy & Security > Screen & System Audio Recording, then quit Snapper and open it again.
2. Choose Capture Screen again. Snapper asks where to keep captures: click Save Here to use Documents.
3. The capture opens in the editor. Use Pen and Text to mark it up, and Save Copy to save the result.
4. Choose Video Capture Area and drag out a rectangle. After a three-second countdown it records until you press Stop on the bar, and the video then opens.

Screen recording is used only to make the captures the user asks for. They are saved only in the folder the user chose. The app collects no data, and contacts nothing but the App Store, for the tip below. The app is free with every feature included. Preferences > Donate has one optional in-app purchase, "Buy us a Coffee", a consumable tip to the developer. It unlocks nothing, and it is not a charitable donation. Launch at Startup is off unless the user turns it on in Preferences.
```
