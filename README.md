# Bina

I started Bina to bring Columbina from Genshin Impact into my room on Apple Vision Pro. This repo also contains my macOS toolbox.

## visionOS

Place Columbina in the room and bring her back to the same spot the next time you open Bina. Talk to her by typing or using push-to-talk. You choose which memories to keep on the device.

The prototype requires visionOS 27.2 or later. Open `Bina.xcodeproj` in Xcode and select the `Bina` scheme. A fresh clone uses a placeholder until you add the local Columbina model. Chat requires a MiMo API key.

[Run on Apple Vision Pro](docs/spatial-prototype.md#run-on-apple-vision-pro) · [Model setup](docs/characters/columbina-model.md) · [MiMo setup](docs/text-conversation.md#user-flow)

## macOS

- Keep the display on, prevent idle system sleep, or switch the main display to a compatible 60 Hz mode.
- Check for app updates and review related files before moving an app to the Trash.
- Run Shortcuts or change Bina settings based on time, power source, or which apps are running.
- Monitor system utilization and see the five processes using the most CPU.
- Clear the shared app subfolders created by Parallels Desktop.

The app requires macOS 26 or later. Build with `bash scripts/build-macos.sh release`. [Xcode setup and signing](docs/macos/README.md#run-locally)

Both apps use Simplified Chinese. [Documentation](docs/README.md)
