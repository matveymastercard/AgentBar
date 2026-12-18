# AgentBar

AgentBar puts Codex Desktop controls on the MacBook Pro Touch Bar. Check how much context and usage you have left, switch models, or start a command without leaving the keyboard.

## Requirements

- A MacBook Pro with a physical Touch Bar, running macOS 13 or later
- Codex Desktop
- Xcode with the command-line tools for building from source

AgentBar supports Intel and Apple Silicon. It uses private macOS APIs for the Control Strip and panel presentation. A macOS update or a change to the Codex interface or local file formats can affect compatibility.

## Build and install

Run the following from the repository root.

```sh
./Scripts/build.sh
open artifacts/AgentBar.app
```

The script compiles both architectures, verifies the minimum macOS version and checks the local code signatures. It produces a universal app and two archives in `artifacts/`.

| File | Architecture |
| --- | --- |
| `AgentBar.app` | Intel and Apple Silicon |
| `agentbar-universal.zip` | Intel and Apple Silicon |
| `agentbar-arm64.zip` | Apple Silicon only |

To install, quit any running copy of AgentBar and move `AgentBar.app` to `~/Applications`. Local builds use an ad hoc signature and are not notarized. macOS may ask you to grant Accessibility access again after replacing the app.

## Using the Touch Bar

AgentBar opens when you switch to Codex. You can also tap the mascot in the Control Strip from another app. Use the menu bar icon to turn off automatic opening or enable **Open at Login**.

| Control | Action |
| --- | --- |
| Mascot in the Control Strip | Return to the last panel |
| Close button | Hide the panel |
| Status row | View the model, project, context and usage limits |
| Slash | Browse 25 command shortcuts |
| Chart | View remaining limits and today's statistics |

Swipe to scroll through commands or models. Tap a moving list to stop it without selecting a button. Pause before lifting your finger to stop scrolling immediately.

## Commands

Choose **Allow Command Input…** from the menu bar and grant AgentBar Accessibility access in System Settings. AgentBar brings Codex to the foreground if needed.

| Gesture | Shortcuts |
| --- | --- |
| Tap to insert. Hold until the green fill completes and release to press Enter once. | `/plan`, `/fast`, `/status`, `/compact`, `/side`, `/fork`, `/mcp`, `/new`, `/pet`, `/memory`, `/pin` |
| Tap to open a Touch Bar picker. | `/model`, `/reasoning` |
| Insert only, even when held. Finish the action in Codex. | `/goal`, `/persistent`, `/draw`, `/page`, `/slides`, `/feedback`, `/usage`, `/rename`, `/init`, `/share`, `/archive`, `/delete` |

The green fill starts after 0.1 seconds and takes another 0.6 seconds to complete. Slide sideways to cancel. A command may open another menu in Codex.

AgentBar checks the message field before typing. It leaves an existing draft alone and skips insertion if the field already contains exactly the selected command. Before pressing Enter, it checks focus and the full command again. It does not use the clipboard.

## Model and reasoning

Tap a model to select it. For reasoning effort, slide along the scale and release at the desired level. Tap the infinity button separately for Persistent mode. Tap the left arrow to go back. Reduce Motion disables the animated highlights and particles.

Both pickers work with a draft in the message field. They operate the Codex controls without typing or pressing Enter. AgentBar selects models by their full names. If the reasoning slider does not support direct adjustment through Accessibility, AgentBar sends a click to the verified Codex window without moving the pointer. This fallback uses an undocumented macOS function.

AgentBar checks the resulting selection and whether the menu closed. If the selection succeeded but the menu stayed open, the Touch Bar displays a notice. The last result stays in memory until you quit and is available from the menu bar.

## Language

**Language** offers System, English and Russian. Changes take effect immediately. System uses English when the primary language is not Russian.

**Codex Command Language** controls the search text independently of the button labels. Automatic uses the Codex input hint and accessibility language, then falls back to the AgentBar language. If a shortcut finds no matches, set this option to the language of your Codex interface.

## Data and privacy

AgentBar reads Codex files locally. It does not require an API key or send session logs to a server. Commands you confirm run in Codex and can use your account limits.

- `~/.codex/models_cache.json` supplies models and supported reasoning levels. While Codex is active and the panel is visible, AgentBar checks the current window's model selector. If it cannot read the selector, it uses the last confirmed choice or the most recent session.
- `~/.codex/sessions` supplies activity and usage statistics. AgentBar follows the most recently active desktop conversation, which can differ from the open tab. It excludes child sessions and skips symbolic links, files owned by other users and individual records over 4 MiB.

Daily token totals include cached input. The five-hour and weekly bars show remaining usage and turn orange below 15%. Context usage is estimated from the latest response. Project names and usage can be visible on the Touch Bar.

## License

[MIT](LICENSE)
