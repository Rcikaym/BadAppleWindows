# Bad Apple Windows

Open **Bad Apple Windows.app**, then click **Play Bad Apple**. Each piece is a real macOS window with a native title bar. The dark parts of the video leave your desktop visible. The app plays the soundtrack and uses the same playback clock to select video frames.

Use **Pause** or **Resume** to keep your place. **Stop**, Escape, or Command–period clears the stage. **Open Video…** lets you play a local landscape MP4 or MOV.

## Build

Run `./build.sh` with the Xcode command line tools installed. The script checks pixel sampling, rectangle merging, and screen coordinates before signing the app locally. If a file named `Bad Apple.mp4` is present beside the script, the build bundles it for offline playback.

The animation fits the available screen space above the compact playback controls. The app updates at up to 30 frames per second and uses up to 256 tile windows. Narrow or short tiles hide any window buttons that would be clipped. It favors larger rectangles when a frame has more detail than the window limit can represent.

Based on the [empty-windows reference](https://youtu.be/EZpZwunMzuE). The bundled video is the [Internet Archive copy of the 60 fps Shadow Art PV](https://archive.org/details/hd-60-fps-bad-apple-shadow-art-pv-720-x-960-60fps).
