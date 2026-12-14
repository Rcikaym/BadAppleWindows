# Bad Apple Windows

Open **Bad Apple Windows.app**, then click **Play Bad Apple**. Each piece is a real macOS window with a native title bar. The dark parts of the video leave your desktop visible. The app plays the soundtrack and uses the same playback clock to select video frames.

Press Space or use **Playback → Play / Pause** to pause or resume. The playback controls reappear when paused. **Stop**, Escape, or Command–period clears the stage. **Open Video…** lets you play a local landscape MP4 or MOV.

## Build

Run `./build.sh` with the Xcode command line tools installed. The script checks pixel sampling, rectangle merging, and screen coordinates before signing the app locally. To bundle the song and animation for offline playback, download the MP4 from the source below and save it beside the script as `Bad Apple.mp4` before building. You can also open a local video from the app.

The animation stretches to every edge of the display where you start playback. The controls, menu bar, and Dock tuck away while the animation plays. The app updates at up to 20 frames per second and uses up to 80 tile windows. Narrow or short tiles hide any window buttons that would be clipped. It favors larger rectangles when a frame has more detail than the window limit can represent.

Based on the [empty-windows reference](https://youtu.be/EZpZwunMzuE). The bundled video is the [Internet Archive copy of the 60 fps Shadow Art PV](https://archive.org/details/hd-60-fps-bad-apple-shadow-art-pv-720-x-960-60fps).
