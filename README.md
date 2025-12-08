# SteadyFinder

A lightweight macOS utility that keeps your Finder windows at a consistent size and position.

## Features

- **Automatic Window Management** - Automatically applies your preferred size and position to new Finder windows
- **Flexible Positioning** - Choose from preset positions (center, corners) or set a custom position
- **Global Shortcut** - Press `Cmd+Ctrl+F` to instantly apply settings to all open Finder windows
- **Menu Bar Access** - Optional menu bar icon for quick access to controls
- **Launch at Login** - Start SteadyFinder automatically when you log in
- **Capture Current Settings** - Capture the size and position of your current Finder window with one click

## Requirements

- macOS 13.0 or later
- Accessibility permissions (required to resize windows)

## Installation

1. Download the latest release from the [Releases](../../releases) page
2. Move `SteadyFinder.app` to your Applications folder
3. Launch SteadyFinder
4. Grant Accessibility permissions when prompted (System Settings → Privacy & Security → Accessibility)

## Usage

1. Launch SteadyFinder - the settings window will appear
2. Set your preferred window size and position
3. Enable "Apply to new windows" to automatically manage new Finder windows
4. Optionally enable "Launch at login" to start automatically

### Menu Bar

Enable the menu bar icon for quick access to:
- Toggle SteadyFinder on/off
- Apply settings to all windows
- Open a new Finder window
- Relaunch Finder
- Access settings

### Keyboard Shortcut

Press `Cmd+Ctrl+F` to instantly apply your settings to all open Finder windows (when enabled in settings).

## Building from Source

1. Clone the repository
2. Open `SteadyFinder.xcodeproj` in Xcode
3. Build and run (Cmd+R)

## License

MIT License - see [LICENSE](LICENSE) for details.
