# Pairtone 2.5.0

[Download Pairtone.dmg](https://github.com/adhithyapandiri-a11y/Pairtone/releases/latest/download/Pairtone.dmg) · [ZIP](https://github.com/adhithyapandiri-a11y/Pairtone/releases/latest/download/Pairtone.zip) · [Release notes](https://github.com/adhithyapandiri-a11y/Pairtone/releases/latest)

**[Listen in your browser](https://pairtone.vercel.app)** by scanning a QR code, opening an invite link or entering a six-digit room code. Only the host needs the Mac app for web rooms.

Install **Pairtone 2.5.0 build 19** on the host Mac. Local rooms still work with the 2.2.0 and 2.2.1 Mac apps. The universal download works on Apple silicon and Intel Macs running macOS 14.2 or later. Open the DMG, drag Pairtone to Applications, eject the disk image, then open Pairtone from Applications. Click the waveform in the menu bar to change modes. The title and tabs stay in place as you switch modes. Scroll below the tabs to see extra guests or settings.

| Mode | What this Mac does |
| --- | --- |
| **Speakers** | Plays through the built-in speakers alone or with a Bluetooth speaker using measured timing correction. |
| **Host** | Hosts up to 32 browser listeners or a local room with up to four guest Macs. Bluetooth is optional. |
| **Join** | Enters the host’s code, listens on built-in speakers and can share audio with permission. |

The download is ad hoc signed and has no Apple notarization. macOS may block downloaded apps. You can also [build from source](#build-and-run). If upgrading from the first beta, quit both older apps before opening this version. Pairtone uses the previous sender’s saved speaker settings.

### Web listening

[Pairtone](https://pairtone.vercel.app/) and the [older test link](https://pairtone.vercel.app/test/) open the same receiver. Use the host’s invite for the fastest connection. You can also scan a QR code or type the six digits. Scanning uses the camera locally and stops on a match, cancellation or when the page is hidden. Listening requires no microphone access.

The Mac host determines the format shown under the player. Version 2.5 sends Opus stereo. The lossless Mac beta sends 32-bit stereo PCM, about 1.4 GB per hour per listener at 48 kHz before network overhead. Both formats use one direct playback path. The browser adjusts for clock drift and converts sample rates when needed.

[Pairtone Studio](https://pairtone-studio.vercel.app/) hosts from the browser. Use [Studio’s join page](https://pairtone-studio.vercel.app/listen/) for Studio rooms. See the [Studio guide](WebStudio/README.md) for capture options and timing limits.

## Update Pairtone

**Coming from 2.2.0 or earlier?** Pause playback, leave any room and quit Pairtone. Drag the new app into Applications and choose **Replace**. You can keep your settings and speaker corrections.

Starting in 2.2.1, open the waveform menu, choose **Speakers** and scroll to **Check for Updates…** under **Open at login**. Pause playback and finish any room or speaker setup first. If a newer version is available, choose **Install Update**, then **Install and Relaunch**. Run Pairtone from Applications so the updater can replace it there.

Checks are manual. [Sparkle](https://sparkle-project.org/documentation/) contacts GitHub for the latest release when you check. Pairtone requires a signed feed for its bundle identifier and verifies the ZIP signature before extraction. Apple notarization is separate. macOS may ask for audio access again after an update.

## Use the on/off switch

In **Speakers** or **Host**, turn on the switch beside Pairtone to route sound. The Mac speakers work on their own, even with no other devices connected. **Start sharing** is a separate action. Turning on the switch alone never starts a network stream.

If you connect a Bluetooth speaker while routing to this Mac, **Speakers** now shows the device by name. Pause playback, stop Wi-Fi sharing if active, and click **Add** to use both outputs. The speaker’s saved timing applies immediately. If the switch fails, Pairtone tries to restore the Mac speakers.

**Refresh** checks again for connected Bluetooth outputs. A speaker in **Connected · Mono** stays visible but cannot play alongside the Mac until it returns to stereo. If that speaker is the default microphone, **Use Mac microphone** changes the system input for apps following the macOS default. Pairtone never changes it automatically. Close any apps still using the Bluetooth microphone. Once stereo returns, the speaker becomes available automatically. If necessary, reconnect it. To pair a new device, use macOS Bluetooth settings first. When routing is off, Pairtone automatically selects an available Bluetooth speaker.

Click outside the panel to dismiss it. Routing, sharing and receiving continue in the menu bar. Pause before switching off because regular macOS volume may be louder.

## Listen together over the internet

1. On the Mac, choose **Host → Create web room**. Show the QR code or click **Copy invite** and share the link privately. Anyone with the link can join an unlocked room.
2. Guests scan the QR code or open the link and tap **Join room**. They can also enter the six digits manually at [pairtone.vercel.app](https://pairtone.vercel.app). The page has its own volume, mute, sync status and **Leave room** controls. Browser volume starts at 100% and remembers slider changes on this device when storage is available. The receiver preserves volume changes in the source. For older Opus streams it compensates for bass roll-off and limits peaks above full scale. Start with a comfortable device volume. Leave the tab open. Pairtone keeps listening when minimized where the browser permits background audio. If the OS suspends playback, return to the tab and tap **Resume audio** if shown.
3. Check the listener count. **Anyone with the code can listen**, including to calls and alerts. **Lock room** prevents new listeners from joining. A briefly disconnected listener can return to a locked room from the same tab using a private session token. Pairtone reserves their spot for up to five minutes after a connection loss. **Leave room** releases the spot immediately while connected.
4. Click **Start sharing**. **Stop sharing** pauses the stream. **End room** disconnects all listeners and invalidates the code. When the last listener leaves, sharing stops.

To install the receiver, use **Install** when available or **Add to Home Screen** from your browser menu (Share on iPhone). The installed app opens the join screen. Live listening requires internet access. Pairtone caches the interface for offline launch and keeps the room code and reconnect credentials out of the cache. Opening an invite fills the code from the URL fragment and removes it from the address bar.

The receiver uses the host timestamps to keep playback aligned. After a network interruption it skips audio that is too late and adjusts the amount of audio needed before resuming. Device output buffering, including Bluetooth and mobile playback, can still cause audible differences.

Web rooms are listen-only. The Mac sends one stereo stream to a Cloudflare relay over a secure WebSocket. The relay forwards it to each browser over a separate secure connection. The relay can access the audio in transit. Pairtone does not record it. Service quotas, network interruptions and device sleep can interrupt playback.

The host normally delays playback by 800 ms to allow for internet delivery. Browsers estimate the host clock and continuously adjust playback without test tones or microphone access. **Synced to host clock** describes the playback schedule. The physical sound can still differ across devices, especially with Bluetooth. Use built-in speakers for the closest timing.

## Play together on local Wi-Fi

1. Connect the Macs to the same trusted Wi-Fi. Set comfortable hardware levels and pause playback while changing routes. Allow Local Network access when asked.
2. On the host, open **Host → Create local room**. Give the four-digit code privately to your guests. It expires after two minutes or three failed attempts. **Lock room** stops new invitations. A new code leaves admitted guests connected.
3. On each guest, stop local routing, choose **Join**, select the host’s Mac, enter the host’s code and click **Join room**. The host sees your Mac’s name. Names are self-reported, so verify who is joining before admission.
4. The host clicks **Admit** for each trusted guest, then **Start sharing**. The host’s system audio goes to everyone, including a guest admitted during live playback. Each guest starts at 70% of Master. The speaker icon, slider and timing controls on each guest card adjust playback on that Mac.
5. To let someone add audio, the host turns on **Allow sharing** for that Mac. The guest must then choose **Share my audio**. Allow system audio recording if asked. This shares all system playback, including calls and alerts. Listening alone requires no system audio capture or microphone access.
6. Play music on one or several approved Macs. Guests hear the same combined audio as the host. Guest audio makes an extra trip to the host before playback. Pause the source before stopping to avoid a sudden switch to normal hardware volume.
7. **Stop my audio** returns the guest to listening. The host can also turn off **Allow sharing** or disconnect a guest with **×**. Audio already sent may play briefly while buffers drain. **Stop sharing** pauses the whole room, and guests must opt in again when sharing resumes. **End room** disconnects everyone and invalidates the code.

To measure the group, stop all guest contributions, admit or decline pending guests, pause playback and choose **Measure all Macs** in **Host**. Allow microphone access on the host. Starting measurement closes the current invitation.

### Measure all Macs

Place the Macs in the same quiet room, with the sending Mac near your listening position. Unmute each speaker and use comfortable, audible levels. Pause music and calls, and close other apps that are using the microphone. If you also use Bluetooth, measure that speaker separately before sharing.

The group test starts only when you click **Measure all Macs** while sharing. Pairtone plays short test sweeps from the sender and each receiving Mac in turn. The sender listens for three rounds, adjusts each Wi-Fi output automatically and repeats the rounds to verify the result. Expect roughly 9–21 seconds, depending on group size and saved Bluetooth delay. Bluetooth stays quiet during these sweeps and keeps its own correction.

The check passes only when the measured spread across all Macs, including the sender, is 6 ms or less. Each Mac’s Δ value is its measured difference from the sender. If a Mac cannot be heard, disconnects, needs more than 150 ms of correction, or fails verification, Pairtone restores the previous group settings. Cancel also restores those settings.

If Pairtone cannot hear the sender while Bluetooth is connected, pause playback, stop sharing, switch routing off, disconnect Bluetooth and retry with the built-in speakers. Check the built-in microphone input level and keep both Macs nearby.

Corrections apply to the current pairing. Measure again after reconnecting or moving the speakers. You can still change each Mac’s timing in 1 ms steps. Decrease the delay if it sounds late or increase it if it sounds early. Network round trip and audible delay are different measurements. Results depend on the room and microphone position.

Hiding the panel keeps the room active. Choose **Leave room** to disconnect before switching modes. Sleep, quitting or losing the connection ends the pairing. Ending the room leaves the host’s local routing active.

### If a room does not appear

Check **System Settings → Privacy & Security → Local Network** on both Macs. Allow incoming connections on the host if macOS asks. Generate a fresh code on the host and refresh the list in **Join**. Guest networks can isolate devices. Unplug wired headphones on guest Macs so their built-in stereo speakers are available.

## Build and run

You'll need macOS 14.2 or later and Xcode Command Line Tools with Swift, Clang and the macOS 26 SDK or newer. Building from source also requires stable Rust with Cargo and rustup for the pairing library. These tools are unnecessary for the downloaded app. Pairtone has been tested on Apple silicon. It uses Core Audio and requires no additional audio driver.

```sh
git clone https://github.com/adhithyapandiri-a11y/Pairtone.git
cd Pairtone
rustup target add aarch64-apple-darwin x86_64-apple-darwin
./build.sh ./Pairtone.app
open ./Pairtone.app
```

The first build downloads Sparkle 2.11.1 from its GitHub release. The build checks the archive against a pinned SHA-256 digest and bundles the framework and its license. The build script runs the tests, combines the Intel and Apple silicon builds into one executable and signs the app with an ad hoc signature. Quit Pairtone before replacing a running build. macOS may request audio permissions again after a rebuild.

### Package the app

To create both downloads from one tested build on macOS, use a Python virtual environment with dmgbuild installed.

```sh
python3 -m venv .build/packaging
source .build/packaging/bin/activate
python -m pip install dmgbuild==2.0.0
./package.sh .build/release
```

### Publish an update

Increase both version strings in `Info.plist` and use a higher numeric `CFBundleVersion` for every release. After packaging, the publisher runs the following on the Mac with the Pairtone signing key.

```sh
./Packaging/sign-release.sh .build/release
```

The script checks the Keychain account `local.pairtone.mac.updates` against the embedded public key, generates a signed feed and verifies the feed and ZIP. Keep the private key backed up securely. Never commit or upload it. Contributors can build and package without this key.

Publish **Pairtone.dmg**, **Pairtone.zip**, **appcast.xml** and **SHA256SUMS.txt** together as assets of the latest stable GitHub release. Use the tag `v<CFBundleShortVersionString>`. The feed points to the ZIP for that tag. Keep the filenames and signed feed unchanged. Verify the [live feed](https://github.com/adhithyapandiri-a11y/Pairtone/releases/latest/download/appcast.xml) matches the signed file before testing **Check for Updates…**.

## Measure a Bluetooth speaker

1. Connect a stereo Bluetooth speaker and unplug wired headphones. In Audio MIDI Setup, check that the speaker and built-in output use the same sample rate. Make sure both are audible at comfortable volumes.
2. Open Pairtone from the waveform icon in the menu bar. Pause media and choose **Measure & sync**. Allow microphone access for calibration and system audio recording for playback.
3. Keep the room quiet for about 13 seconds. Six chirps measure the gap and six more check the correction. Pairtone saves a new delay only when the second pass measures a gap of 6 ms or less at the Mac microphone.
4. Resume playback. If you hear a slight echo from your seat, use the **−** and **+** buttons to adjust the delay in 1 ms steps. Move right if the Mac plays first and left if Bluetooth plays first.

## The glass panel

Pairtone uses native Liquid Glass on macOS 26 and later. Each section shows the live background behind the panel. On older supported versions the panel uses translucent system material. For solid panels, enable Reduce Transparency in System Settings → Accessibility → Display.

Drag the Pairtone name to move the panel. The × button or Command-W hides it while playback continues. Click the menu bar waveform to reopen it. In Speakers and Host, the switch beside the name turns audio routing on and off.

## Adjust volume

**Speakers** and **Host** share one master volume and mute setting across the Mac, Bluetooth and paired receivers. The first output profile used after upgrading supplies the initial master level. The sliders under the speaker names let you balance the Mac and Bluetooth speaker independently. Click the master speaker icon, the laptop icon or the Bluetooth speaker icon to mute or unmute that channel without losing its level. Pairtone remembers the levels and mute states for each Bluetooth speaker.

Keep all speaker levels audible for calibration. Pairtone skips automatic measurement if any required channel is zero or muted.

## Control master volume from the keyboard

**Link Master to macOS volume** uses Core Audio, with no keyboard monitoring or Accessibility permission. If you granted Pairtone Accessibility or System & App Protection Override in an older version, you can turn it off in Privacy & Security. System audio capture for routing and sharing is separate.

When the default output is a supported speaker in the active route, Pairtone links Master to its volume and mute controls. It starts at the quieter of the saved Master and hardware volumes, preserving mute. Changes made with the volume keys, Control Center or Master affect the linked output and the rest of the room. The linked output gets the master level once in hardware. Other speakers apply it in software, relative to their own hardware volumes. A guest’s own keys still adjust that guest’s local playback. The host controls the shared Master.

The macOS volume and mute setting remain when routing stops. Pause before switching routes. Disable linking for software-only Master controls. When linking is enabled but the selected output does not support it, use **Control–Option–↑**, **Control–Option–↓** and **Control–Option–M** if available, or adjust the Master slider.

## Reconnect automatically

Enable **Auto-sync** for your speaker. Pairtone waits for the stereo output to become available and restores the saved delay. When the speaker disconnects, Pairtone stops routing. Switching off playback pauses automatic starts until the next connection.

- **Check with tones on reconnect** gives you six seconds to skip the microphone test. Pairtone keeps the saved timing if it detects playback during the countdown, the microphone is busy, or the check fails. Turn this option off for silent reconnection.
- **Open at login** starts Pairtone when you sign in. Closing the panel leaves the app running in the menu bar. Quitting stops connection monitoring.

## How it works

Pairtone creates a private Core Audio aggregate device with two channels for the local Mac and two more if using Bluetooth. A stereo process tap captures system audio and excludes Pairtone itself. A delay line holds back one pair of output channels by up to 500 ms. The existing default output and Audio MIDI configuration are left in place.

During calibration, a matched filter compares the microphone signal with alternating rising and falling sweeps. The app looks for consistent arrival times across multiple pairs. Microphone calibration runs locally in memory. Bluetooth measurement runs before sharing. Group measurement runs while sharing and only when requested. Pairtone stores speaker identifiers, delays, volume levels and mute settings in macOS preferences. It does not save recordings.

### Network audio and privacy

Bonjour advertises the host’s Mac name while an invitation is open. Each local TCP connection uses a temporary four-digit code with RustCrypto SPAKE2, directional keys derived with HKDF, and CryptoKit AES-GCM for authenticated encryption. Codes stay in memory. The host must admit guests before sending audio. Guests can contribute only when the host grants access and the guest explicitly starts sharing. The host receives each contribution and can hear its contents. Only join rooms you trust.

The host aligns incoming stereo PCM on its clock, combines it with local audio and schedules a common mix for all outputs. Each contributing Mac excludes Pairtone’s own playback from capture and suppresses the immediate local copy. Guest contributions have about 260 ms of extra buffering before the common 360 ms playback buffer. Receivers smooth clock updates across adjacent blocks and fade to silence during gaps. Hardware timing, Bluetooth correction and network conditions also affect latency. Late blocks expire. Each receiving Mac has a separate ±150 ms timing trim.

At 48 kHz, allow about 1.54 Mbit/s per receiving Mac before overhead. Wi-Fi delays or a sleeping Mac can interrupt playback. Added latency makes this mode best for music.

## Limitations

- Timing is measured at the Mac microphone. Moving a speaker or reconnecting Bluetooth can change what you hear. Speaker alignment adds latency and does not correct video lip sync.
- Pairtone expects separate stereo output devices. If Bluetooth switches to a call profile, select the MacBook microphone in the calling app.
- Calls and notifications may play through both speakers. Protected media and exclusive audio paths can bypass capture.
- If music is playing but Pairtone shows no signal, check system audio recording access in **System Settings → Privacy & Security** and relaunch.

## Tests

The build runs tests for volume linking, mute, software gain, fallback shortcuts, Bluetooth discovery and reconnect. Audio tests simulate four independent guest clocks, 162 ms network bursts, 44.1 and 48 kHz playback, lost blocks, calibration, gain ramps and missing outputs. Encrypted loopback tests check wrong codes, invitation lockout, four guests, individual output controls, multiple simultaneous contributions through the room mixer, revocation, stopping and calibration slots. These tests use synthetic samples. They cannot establish real-world Wi-Fi performance or acoustic alignment across separate Macs.
