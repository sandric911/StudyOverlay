<p align="center">
  <img src="docs/assets/cover-en.png" width="100%" alt="StudyOverlay for Mac. The first exercise is Yo ___ (tener) dos hermanos. The suggested answer is tengo.">
</p>

<p align="center">
  <a href="https://github.com/sandric911/StudyOverlay/releases/download/v1.3.1/StudyOverlay-1.3.1-macOS-arm64.zip"><img src="docs/assets/download-en.png" alt="Download StudyOverlay 1.3.1 for Apple Silicon as a ZIP" width="256"></a><br>
  <strong>macOS 14+</strong> · Apple Silicon · 1.2 MB ZIP · <a href="https://github.com/sandric911/StudyOverlay/releases/tag/v1.3.1">Version 1.3.1</a>
</p>

<p align="center">
  <a href="README.md">Русский</a> · <a href="#try-it-offline">Quick start</a> · <a href="#troubleshooting">Troubleshooting</a> · <a href="https://github.com/sandric911/StudyOverlay/issues/new/choose">Get help</a>
</p>

**StudyOverlay** shows a short Spanish hint over the exercise in your browser. Press <kbd>Control</kbd> <kbd>Option</kbd> <kbd>Space</kbd> to check your answer. You type it yourself. StudyOverlay leaves the page and your clipboard untouched.

The app’s **interface is in Russian**. The steps below include the exact labels you’ll see.

## Try it offline

The app comes with **60 Spanish verb exercises**. You can try them without a network connection or API key.

1. **Install the app.** Unzip the [Mac download](https://github.com/sandric911/StudyOverlay/releases/download/v1.3.1/StudyOverlay-1.3.1-macOS-arm64.zip), move StudyOverlay to Applications and open it. This build is ad hoc signed and hasn’t been notarized by Apple. If macOS blocks it, [check Apple’s guidance](https://support.apple.com/en-us/102445) before proceeding.
2. **Allow Screen Recording** for StudyOverlay so it can capture the browser window. Restart the app if macOS asks you to.
3. **Choose Открыть тест** (Open test) at the bottom left. In your browser, you’ll see *Yo ___ (tener) dos hermanos.* Press **Control + Option + Space** to see **1 → tengo** in the bottom right.
4. **Select Next** to try another exercise. When you’re done, press **Control + Option + comma** and choose **Завершить тест** (End test).

<details>
<summary><strong>Move the hint or change its size</strong></summary>

Choose **Подсказка** (Hint) to change the font size, colour, screen corner and margins. **Показать на экране** (Preview) shows a sample for four seconds without capturing the browser or calling a model.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/night.png">
    <img src="docs/assets/overlay.png" width="690" alt="The Hint tab with text size, colour, position, margins and auto-hide controls.">
  </picture>
</p>

</details>

## Controls

| Action | Default shortcut |
| --- | --- |
| Request a fresh hint | <kbd>Control</kbd> <kbd>Option</kbd> <kbd>Space</kbd> |
| Hide or recall the last answer without a new request | <kbd>F6</kbd> or <kbd>Fn</kbd> <kbd>F6</kbd> |
| Open settings | <kbd>Control</kbd> <kbd>Option</kbd> <kbd>,</kbd> |

**Prefer the mouse?** Hold the pointer over the small dot in the bottom right for one second. A ring fills up as you wait. Move away and hover again to turn the page of a long answer or dismiss the last page. No click is needed.

## Use your own exercises

End the offline test. Under **Подключение** (Connection), enter [your own OpenRouter key](https://openrouter.ai/keys) and choose **Сохранить** (Save). Open the exercise in a separate window in Safari, Chrome, Brave, Firefox or [another supported browser](docs/guide.ru.md#окно-и-данные).

> [!IMPORTANT]
> In online mode, each browser request sends a screenshot of the **entire active browser window** to OpenRouter and the model provider. This includes visible tabs and the address bar. Keep personal information out of that window.

The default model is [Gemini 3.1 Flash Lite](https://openrouter.ai/google/gemini-3.1-flash-lite). Model requests, including **Проверить запрос** (Test request), are billed at the provider’s rate. Suggestions can be wrong. Use the app only where hints are allowed.

## Troubleshooting

<details>
<summary><strong>How much do 100 questions cost?</strong></summary>

Offline practice is free. For [Gemini 3.1 Flash Lite](https://openrouter.ai/google/gemini-3.1-flash-lite), 100 requests with 1,200 input and 10 output tokens each would cost **about 3 US cents** at $0.25 per million input tokens and $1.50 per million output tokens. Your total depends on the screenshot, answer length, current rates, retries and optional web search. F6 and paging don’t make new requests.

</details>

<details>
<summary><strong>How do I reopen the app?</strong></summary>

Open StudyOverlay again from Applications or press **Control + Option + comma**. It runs without a Dock icon. Choose **Выйти** (Quit) at the bottom left to exit.

</details>

<details>
<summary><strong>Where are the key and answers stored?</strong></summary>

Your API key stays in macOS Keychain. StudyOverlay logs answers and markings in plain text at `~/Documents/StudyOverlay/log.jsonl`. The log excludes images and your API key. Documents may sync to iCloud. Never attach the log or your key to a public issue.

</details>

<details>
<summary><strong>Why is an answer underlined?</strong></summary>

A target below 100% in **Квиз** (Quiz) deliberately changes some answers and underlines them. Keep the default **100%** to see the model’s original answers.

</details>

<details>
<summary><strong>What does this error mean?</strong></summary>

| Code | What to check |
| --- | --- |
| `SCR` | Enable Screen Recording for StudyOverlay and restart if prompted. |
| `APP`, `WIN` | Bring the browser window with the exercise to the front. |
| `MOCK` | Return to the practice page or choose **Завершить тест** to leave offline mode. |
| `KEY`, `E401`, `E402` | Check your API key and OpenRouter balance. |
| `LONG`, `CUT` | Try showing fewer exercises in the window. |

</details>

<details>
<summary><strong>Build locally with Swift Package Manager</strong></summary>

On macOS 14 or later with Swift 5.10 or later, run these commands from the repository root.

```sh
swift build
swift test
./Scripts/build-app.sh
```

This creates `.build/StudyOverlay.app`. For an existing installation signed with an Apple Development certificate, use the same identity for [updates](docs/guide.ru.md#обновления-на-одном-mac). Replacing it with an ad hoc build may trigger permission prompts.

</details>

---

[All releases](https://github.com/sandric911/StudyOverlay/releases) · [SHA-256 checksum](https://github.com/sandric911/StudyOverlay/releases/download/v1.3.1/SHA256SUMS.txt) · [Report a problem](https://github.com/sandric911/StudyOverlay/issues/new/choose)
