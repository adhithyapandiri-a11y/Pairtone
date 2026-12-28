# Pairtone

Pairtone is a macOS menu bar app that plays audio through your MacBook speakers and a Bluetooth speaker together. It measures the gap with the built-in microphone, delays whichever speaker plays first, and checks the result. It remembers the correction for your next connection.

## Build and run

You'll need macOS 14.2 or later and Xcode Command Line Tools with Swift, Clang and the macOS 26 SDK or newer. Pairtone has been tested on Apple silicon. It uses Core Audio and requires no additional audio driver.

```sh
git clone https://github.com/adhithyapandiri-a11y/Pairtone.git
cd Pairtone
./build.sh ./Pairtone.app
open ./Pairtone.app
```

The build script runs the tests and signs the local app with an ad hoc signature. Quit Pairtone before replacing a running build. macOS may request audio permissions again after a rebuild.

## Sync your speakers

1. Connect a stereo Bluetooth speaker and unplug wired headphones. In Audio MIDI Setup, check that the speaker and built-in output use the same sample rate. Make sure both are audible at comfortable volumes.
2. Open Pairtone from the waveform icon in the menu bar. Pause media and choose **Measure & sync**. Allow microphone access for calibration and system audio recording for playback.
3. Keep the room quiet for about 13 seconds. Six chirps measure the gap and six more check the correction. Pairtone saves a new delay only when the second pass measures a gap of 6 ms or less at the Mac microphone.
4. Resume playback. If you hear a slight echo from your seat, use the **−** and **+** buttons to adjust the delay in 1 ms steps. Move right if the Mac plays first and left if Bluetooth plays first.

## The glass panel

Pairtone uses native Liquid Glass on macOS 26 and later. Each section shows the live background behind the panel. On older supported versions the panel uses translucent system material. For solid panels, enable Reduce Transparency in System Settings → Accessibility → Display.

Drag the Pairtone name to move the panel. The × button or Command-W hides it while playback continues. Click the menu bar waveform to reopen it. The switch beside the name turns audio routing on and off.

## Adjust volume

Use **Master volume** to change both outputs together. The sliders under the speaker names let you balance the Mac and Bluetooth speaker independently. Click the master speaker icon, the laptop icon or the Bluetooth speaker icon to mute or unmute that channel without losing its level. Pairtone remembers the levels and mute states for each Bluetooth speaker.

The controls apply while Pairtone is routing audio. At 100%, Pairtone passes the signal through at its existing level. A master level of 50% and a speaker level of 50% give that speaker 25% of the original signal amplitude. Volume changes leave your hardware levels and timing correction alone. If you turn routing off, regular macOS audio resumes at its own volume, even if Pairtone was muted.

Calibration tones follow the same volume settings. Keep all three levels audible for calibration. Pairtone skips automatic measurement if any level is zero or muted.

## Control master volume from the keyboard

Turn on **Use volume and mute keys** and start routing. If **Enable direct keys** appears, click it and allow Pairtone in **System Settings → Privacy & Security → Accessibility**. If your keyboard uses standard function keys, hold Fn with F10, F11 or F12.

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

Pairtone creates a private, four-channel Core Audio aggregate device with drift compensation. A stereo process tap captures system audio and excludes Pairtone itself. A delay line holds back one pair of output channels by up to 500 ms. The existing default output and Audio MIDI configuration are left in place.

During calibration, a matched filter compares the microphone signal with alternating rising and falling sweeps. The app looks for consistent arrival times across multiple pairs. Audio is processed locally in memory. Pairtone stores speaker identifiers, delays, volume levels and mute settings in macOS preferences. It does not save audio recordings or transmit them over the network.

## Limitations

- Timing is measured at the Mac microphone. Moving a speaker or reconnecting Bluetooth can change what you hear. Speaker alignment adds latency and does not correct video lip sync.
- Pairtone expects separate stereo output devices. If Bluetooth switches to a call profile, select the MacBook microphone in the calling app.
- Calls and notifications may play through both speakers. Protected media and exclusive audio paths can bypass capture.
- If music is playing but Pairtone shows no signal, check system audio recording access in **System Settings → Privacy & Security** and relaunch.

## Tests

The build runs `AutoTests.swift` for volume key decoding, mixer settings and reconnect behavior and `Tests.mm` for stereo routing and simulated acoustic measurements. These cover positive and negative delays, reflections, noise, unequal speaker levels, volume ramps, mute, silence and missing output. A physical microphone test is still needed to check your own setup.
