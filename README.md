# Pairtone 2.1.3

[Download Pairtone.dmg](https://github.com/adhithyapandiri-a11y/Pairtone/releases/latest/download/Pairtone.dmg) · [ZIP](https://github.com/adhithyapandiri-a11y/Pairtone/releases/latest/download/Pairtone.zip) · [Release notes](https://github.com/adhithyapandiri-a11y/Pairtone/releases/latest)

**Update all Macs to 2.1 before pairing.** Earlier versions use a different pairing protocol. Install the same **Pairtone.app** on every Mac. The universal download works on Apple silicon and Intel Macs running macOS 14.2 or later. Open the DMG, drag Pairtone to Applications, eject the disk image, then open Pairtone from Applications. Click the waveform in the menu bar to change modes.

| Mode | What this Mac does |
| --- | --- |
| **Speakers** | Plays through the built-in speakers alone or with a Bluetooth speaker using measured timing correction. |
| **Send** | Shares system audio with up to four other Macs on the same network. Bluetooth is optional. |
| **Receive** | Plays the incoming stream through its built-in speakers. |

The download is ad hoc signed and has no Apple notarization. macOS may block downloaded apps. You can also [build from source](#build-and-run). If upgrading from the first beta, quit both older apps before opening this version. Pairtone uses the previous sender’s saved speaker settings.

## Use the on/off switch

In **Speakers** or **Send**, turn on the switch beside Pairtone to route sound. The Mac speakers work on their own, even with no other devices connected. **Start sharing** is a separate action. Turning on the switch alone never starts a network stream.

If you connect a Bluetooth speaker while routing to this Mac, **Speakers** now shows the device by name. Pause playback, stop Wi-Fi sharing if active, and click **Add** to use both outputs. The speaker’s saved timing applies immediately. If the switch fails, Pairtone tries to restore the Mac speakers.

**Refresh** checks again for connected Bluetooth outputs. A speaker in **Connected · Mono** stays visible but cannot play alongside the Mac until it returns to stereo. If that speaker is the default microphone, **Use Mac microphone** changes the system input for apps following the macOS default. Pairtone never changes it automatically. Close any apps still using the Bluetooth microphone. Once stereo returns, the speaker becomes available automatically. If necessary, reconnect it. To pair a new device, use macOS Bluetooth settings first. When routing is off, Pairtone automatically selects an available Bluetooth speaker.

Click outside the panel to dismiss it. Routing, sharing and receiving continue in the menu bar. Pause before switching off because regular macOS volume may be louder.

## Play through another Mac

1. Connect the Macs to the same private Wi-Fi. Set a comfortable hardware volume on each. Pause playback while changing routes.
2. On each listening Mac, open Pairtone and choose **Receive → Start receiving**. Allow local network access if asked. A four-digit code appears. It expires after two minutes or three failed attempts. Click Start receiving again for a new code. If local routing is on, pause playback and switch routing off first.
3. On the Mac playing the audio, choose **Send**. Allow local network access. Select the other Mac, enter its code and click **Pair**. Pairing alone starts no audio when sharing is off.
4. Check the listed outputs. If a stereo Bluetooth speaker is selected, Pairtone includes it and uses its saved timing. Disconnect Bluetooth before starting if you only want the Macs.
5. Click **Start sharing**. Allow system audio recording on the sender if asked. Play something quietly. **Master** affects all outputs. Each receiver has a separate mute button, level and timing adjustment. A fresh Mac-only setup starts at 30% master volume. Each receiver starts at 70% of master.
6. To measure the group, pause audio and choose **Measure all Macs** in **Send**. Allow microphone access on the sender if asked.

### Measure all Macs

Place the Macs in the same quiet room, with the sending Mac near your listening position. Unmute each speaker and use comfortable, audible levels. Pause music and calls, and close other apps that are using the microphone. If you also use Bluetooth, measure that speaker separately before sharing.

The group test starts only when you click **Measure all Macs** while sharing. Pairtone plays short test sweeps from the sender and each receiving Mac in turn. The sender listens for three rounds, adjusts each Wi-Fi output automatically and repeats the rounds to verify the result. Expect roughly 9–21 seconds, depending on group size and saved Bluetooth delay. Bluetooth stays quiet during these sweeps and keeps its own correction.

The check passes only when the measured spread across all Macs, including the sender, is 6 ms or less. Each Mac’s Δ value is its measured difference from the sender. If a Mac cannot be heard, disconnects, needs more than 150 ms of correction, or fails verification, Pairtone restores the previous group settings. Cancel also restores those settings.

If Pairtone cannot hear the sender while Bluetooth is connected, pause playback, stop sharing, switch routing off, disconnect Bluetooth and retry with the built-in speakers. Check the built-in microphone input level and keep both Macs nearby.

Corrections apply to the current pairing. Measure again after reconnecting or moving the speakers. You can still change each Mac’s timing in 1 ms steps. Decrease the delay if it sounds late or increase it if it sounds early. Network round trip and audible delay are different measurements. Results depend on the room and microphone position.

**Stop sharing** ends network audio but keeps the local route and volume in place. Pause playback before switching routing off or quitting because macOS resumes at its own hardware volume. Pairing another Mac during a stream immediately includes it.

While receiving, the menu bar icon changes to a speaker. Hiding the panel keeps playback running. Choose **Stop receiving** to disconnect before switching modes. Sleep, quitting or losing the connection ends the pairing. Start receiving again for a fresh code. Returning to Speakers or Send restores normal Bluetooth auto-routing behavior.

### If a Mac does not appear

Check **System Settings → Privacy & Security → Local Network** on both Macs. Allow incoming connections for the receiver if macOS asks. Use the refresh button in **Send**. Guest Wi-Fi that isolates devices can block discovery or playback. The receiver uses its built-in stereo speakers, so unplug headphones. If **Enable volume keys** appears after updating, review the [keyboard permissions](#control-master-volume-from-the-keyboard).

## Build and run

You'll need macOS 14.2 or later and Xcode Command Line Tools with Swift, Clang and the macOS 26 SDK or newer. Building from source also requires stable Rust with Cargo and rustup for the pairing library. These tools are unnecessary for the downloaded app. Pairtone has been tested on Apple silicon. It uses Core Audio and requires no additional audio driver.

```sh
git clone https://github.com/adhithyapandiri-a11y/Pairtone.git
cd Pairtone
rustup target add aarch64-apple-darwin x86_64-apple-darwin
./build.sh ./Pairtone.app
open ./Pairtone.app
```

The build script runs the tests, combines the Intel and Apple silicon builds into one executable and signs the app with an ad hoc signature. Quit Pairtone before replacing a running build. macOS may request audio permissions again after a rebuild.

### Package the app

To create both downloads from one tested build on macOS, use a Python virtual environment with dmgbuild installed.

```sh
python3 -m venv .build/packaging
source .build/packaging/bin/activate
python -m pip install dmgbuild==2.0.0
./package.sh .build/release
```

## Measure a Bluetooth speaker

1. Connect a stereo Bluetooth speaker and unplug wired headphones. In Audio MIDI Setup, check that the speaker and built-in output use the same sample rate. Make sure both are audible at comfortable volumes.
2. Open Pairtone from the waveform icon in the menu bar. Pause media and choose **Measure & sync**. Allow microphone access for calibration and system audio recording for playback.
3. Keep the room quiet for about 13 seconds. Six chirps measure the gap and six more check the correction. Pairtone saves a new delay only when the second pass measures a gap of 6 ms or less at the Mac microphone.
4. Resume playback. If you hear a slight echo from your seat, use the **−** and **+** buttons to adjust the delay in 1 ms steps. Move right if the Mac plays first and left if Bluetooth plays first.

## The glass panel

Pairtone uses native Liquid Glass on macOS 26 and later. Each section shows the live background behind the panel. On older supported versions the panel uses translucent system material. For solid panels, enable Reduce Transparency in System Settings → Accessibility → Display.

Drag the Pairtone name to move the panel. The × button or Command-W hides it while playback continues. Click the menu bar waveform to reopen it. In Speakers and Send, the switch beside the name turns audio routing on and off.

## Adjust volume

**Speakers** and **Send** share one master volume and mute setting across the Mac, Bluetooth and paired receivers. The first output profile used after upgrading supplies the initial master level. The sliders under the speaker names let you balance the Mac and Bluetooth speaker independently. Click the master speaker icon, the laptop icon or the Bluetooth speaker icon to mute or unmute that channel without losing its level. Pairtone remembers the levels and mute states for each Bluetooth speaker.

The controls apply while Pairtone is routing audio. At 100%, Pairtone passes the signal through at its existing level. A master level of 50% and a speaker level of 50% give that speaker 25% of the original signal amplitude. Volume changes leave your hardware levels and timing correction alone. If you turn routing off, regular macOS audio resumes at its own volume, even if Pairtone was muted.

Calibration tones follow the same volume settings. Keep all three levels audible for calibration. Pairtone skips automatic measurement if any level is zero or muted.

## Control master volume from the keyboard

Turn on **Use volume and mute keys** and start routing. If **Enable volume keys** appears under Master, click it to open System Settings. In **Privacy & Security**, look for **System & App Protection Override** on macOS 27.3 or **Accessibility** on earlier systems. Check that you are authorizing the copy of Pairtone in Applications. This is broad access that can allow control of your Mac. Grant it only if you trust the app. The fallback shortcuts below work without that permission.

If your keyboard uses standard function keys, hold Fn with F10, F11 or F12.

- **Mute** toggles both outputs together and remembers the master level. Holding Mute toggles once.
- **Volume Up** raises the master by five percentage points and unmutes it.
- **Volume Down** lowers the master by five percentage points and keeps it muted if already muted.

These controls preserve the individual speaker settings and timing. A small indicator shows the level or mute state when the panel is closed. Pairtone handles system-defined media events on a separate thread and checks for interruptions while routing. Typing and modified media keys pass through. During calibration and when routing is off, the keys keep their usual macOS behavior.

If direct control is unavailable, use **Control–Option–↑**, **Control–Option–↓** and **Control–Option–M**. If another app has claimed the mute shortcut, the arrow shortcuts can still work. Pairtone releases the shortcuts when direct keys become available. Turn off **Use volume and mute keys** to disable both methods.

## Reconnect automatically

Enable **Auto-sync** for your speaker. Pairtone waits for the stereo output to become available and restores the saved delay. When the speaker disconnects, Pairtone stops routing. Switching off playback pauses automatic starts until the next connection.

- **Check with tones on reconnect** gives you six seconds to skip the microphone test. Pairtone keeps the saved timing if it detects playback during the countdown, the microphone is busy, or the check fails. Turn this option off for silent reconnection.
- **Open at login** starts Pairtone when you sign in. Closing the panel leaves the app running in the menu bar. Quitting stops connection monitoring.

## How it works

Pairtone creates a private Core Audio aggregate device with two channels for the local Mac and two more if using Bluetooth. A stereo process tap captures system audio and excludes Pairtone itself. A delay line holds back one pair of output channels by up to 500 ms. The existing default output and Audio MIDI configuration are left in place.

During calibration, a matched filter compares the microphone signal with alternating rising and falling sweeps. The app looks for consistent arrival times across multiple pairs. Microphone calibration runs locally in memory. Bluetooth measurement runs before sharing. Group measurement runs while sharing and only when requested. Pairtone stores speaker identifiers, delays, volume levels and mute settings in macOS preferences. It does not save recordings.

### Network audio and privacy

Bonjour advertises the receiving Mac’s name on the local network while it waits for pairing. The listing closes after pairing. Pairtone uses a temporary four-digit code with the RustCrypto SPAKE2 library. The apps exchange pairing messages over TCP, derive separate send and receive keys with HKDF and use CryptoKit AES-GCM to authenticate and encrypt each record. Audio starts only after both sides have confirmed their keys. Codes stay in memory. Only give a code to someone you trust. The receiver accepts one sender at a time.

Sharing sends all captured system playback, including alerts, calls and other private audio, to the paired receivers. The audio travels directly over the local network. The receiver needs neither microphone nor system capture access. Pairtone exchanges clock probes, filters high round trips and schedules time-stamped 16-bit stereo PCM against the receiving speaker’s hardware clock. The shared 240 ms buffer is added to local playback too. Each receiver can shift playback by ±150 ms. Late blocks expire. Clock probes continue during playback. The optional acoustic test corrects the remaining timing difference at the sender’s microphone.

At 48 kHz, allow about 1.54 Mbit/s per receiving Mac before overhead. Wi-Fi delays or a sleeping Mac can interrupt playback. Added latency makes this mode best for music.

## Limitations

- Timing is measured at the Mac microphone. Moving a speaker or reconnecting Bluetooth can change what you hear. Speaker alignment adds latency and does not correct video lip sync.
- Pairtone expects separate stereo output devices. If Bluetooth switches to a call profile, select the MacBook microphone in the calling app.
- Calls and notifications may play through both speakers. Protected media and exclusive audio paths can bypass capture.
- If music is playing but Pairtone shows no signal, check system audio recording access in **System Settings → Privacy & Security** and relaunch.

## Tests

The build runs `AutoTests.swift` for volume key decoding, mixer settings and reconnect behavior and `Tests.mm` for stereo routing and simulated acoustic measurements. These cover positive and negative delays, reflections, noise, unequal speaker levels, volume ramps, mute, silence and missing output. The audio tests also simulate synchronized playback with differing sample rates, clock offsets and Bluetooth delays. `LinkTests.swift` runs the sender and receiver over encrypted loopback connections using a simulated speaker. It checks rejection of an incorrect code, clock estimation, frame delivery, mute, gain, stop, fresh pairing codes, correction rollback and targeted sweeps across four simultaneous receivers. These tests do not prove acoustic alignment across real Macs.
