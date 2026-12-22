# Changelog

## 2.1

First native Windows build, with the window and a VST3 version. Presets from 2.0 still load.

Added
- The CHIMERA window
- VST3 version
- True-peak stage on the final output. Latency is 29 samples longer: 346 at 44.1 kHz, 366 at 48 kHz

Fixed
- Output could go over CEILING by up to 0.44 dB
- Crash when the plugin was added and removed quickly, for example during a plugin scan
- Reopening the editor reset the knobs to 0
- Memory use grew by about 140 MB per hour of audio
- Offline renders could freeze if ngspice stopped
- Host modulation was saved into the project as the knob's own value
- Values were misread on Windows set to a language with a decimal comma
- The plugin did not load from folders with accented names
- The RPM switch always sent 7200
- `reset()` left some state in the TWIN voice

Changed
- ngspice starts about a second after playback is activated, not when the plugin loads
- Damaged saved states are refused instead of half loaded
- Sample rates outside 8-400 kHz pass audio through unprocessed

## 2.0

First version. CLAP only, built on Linux, no window.
