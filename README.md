# QuickChat

A small native macOS menu-bar chat app for quick questions, rewrites, code discussion, and screenshots. Built with SwiftUI and AppKit, without third-party runtime dependencies or a Codex process.

<p align="center">
  <img src="assets/quickchat-screenshot.png" alt="QuickChat answering a question with formatted text and code" width="680">
</p>

## Build and run

Requires macOS 14 or later and Xcode / Swift 6 or later. The build targets the current Mac's architecture.

```sh
./scripts/build.sh
open dist/QuickChat.app
```

The bundle is ad-hoc signed for local use. It is not notarized for public distribution. You can copy it to Applications yourself. Rebuilding an ad-hoc signed app may cause macOS to ask for Keychain access again.

The bundled app icon comes from `assets/quickchat-icon-concept.png`. After changing the artwork, run `bash scripts/build-icon.sh` to regenerate `Resources/QuickChat.icon/Assets/artwork.png` and the legacy `Resources/QuickChat.icns`, then rebuild the app. The build requires full Xcode 26 or later to compile the native `.icon` into `Assets.car`. macOS Tahoe uses the full charcoal canvas and applies its own outer mask; earlier releases use the padded `.icns` fallback. The menu bar uses a matching monochrome Q that adapts to the system appearance.

For development:

```sh
./scripts/build.sh debug
./scripts/swift.sh test
```

`scripts/swift.sh` keeps build caches inside `.build/`. The package has no plugins or downloaded dependencies; its manifest runs with SwiftPM's nested sandbox disabled to work inside an already sandboxed development session.

## Everyday use

- **Control–Option–Space** opens or hides QuickChat. Window size and position are saved across restarts; if the saved display is unavailable, the window opens on an available screen. Change the shortcut in Settings by clicking the recorder and pressing a combination containing Control, Option, or Command.
- **Return** sends. **Shift–Return** inserts a newline.
- **Escape** hides the panel and returns focus to the previous app. An active response continues; use Stop to cancel it.
- QuickChat appears in the Dock while its panel is open. Hiding or closing the panel (including **Command–W**) removes it from the Dock and keeps it running in the menu bar; the menu-bar icon or global shortcut brings it back.
- **Command–N** starts a fresh conversation, including from Settings, carrying your unsent text, screenshots, model, and search choice with you. The draft moves out of the previous chat; its sent messages stay in history. **Command–B** or **View → Toggle Sidebar** toggles searchable history within the existing window size and position. **Command–Comma** opens settings.
- **Command–Down** or **View → Jump to Latest** scrolls to the end of the conversation. A small **Latest** button appears above the composer when you scroll away from the bottom. Return still sends messages; Escape still hides the window.
- **Command–Plus** (or **Command–Equals**) enlarges chat text, **Command–Minus** makes it smaller, and **Command–0** resets it. Messages, code, and the composer resize together. The size is saved across chats and restarts, from 12 to 26 points with a 15-point default.
- Settings opens inside the chat panel; **Escape** or the back arrow returns to your chat with its draft intact. Startup opens only the chat panel.
- **Keep QuickChat on top** in Settings defaults to off. It applies immediately and is saved for the app, across new chats, switching chats, and restarts.
- **Command–V** pastes text or screenshots into the composer. Preview or remove a screenshot before sending. Up to four images per message, 20 MB per image, and 50 megapixels per image.
- Choose an account-provided model in the top bar. Web search defaults to **Auto** and can be switched **Off** per chat. Search availability depends on the model/account. Responses retain clickable source links.
- Replies display embedded Markdown images in place, including web images and inline image data. If an image cannot load, its description stays visible.
- Replies render Markdown headings, nested lists, quotes, tables, links, and inline code. Code blocks have syntax colors for common languages, horizontal scrolling, and a Copy button that preserves the source. A subtle **↔ Scroll** hint appears when code extends offscreen. Unknown languages and very large code blocks stay plain text. Short user messages use compact bubbles; prose caps at 720 points while code can use the full 960-point reply column.
- Right-click a chat to delete it, or right-click the menu-bar icon for settings and Quit.

## Connecting to OpenAI

Choose **Continue with ChatGPT** or **Use API key…** on the welcome screen. You can keep your ChatGPT accounts and one OpenAI API key in macOS Keychain. Switch with **Use ChatGPT** or **Use API key** in **Settings → Connection** (⌘,). The chat footer shows which method pays for the next request, including retries. QuickChat remembers your selection across restarts and only switches when you choose to.

Click the model name or press **⌘K** to search the active connection’s entire catalog, including **Experimental**. Type a name or ID, use **↑/↓** to highlight a result, and press **Return** to select it. **Esc** closes the picker. Spaces, hyphens, and capitalization are interchangeable, so searching for “GPT 6.2 Sol” finds “gpt-6.2-sol” when available.

Click the **bolt beside the model name** to choose **Standard**, **Fast**, or **Ultrafast** when the model supports accelerated responses. QuickChat remembers your choice for that model and saved connection, including retries. ChatGPT supplies the available tiers in its catalog. With an API key, **Project default** follows the project's setting. When the API catalog only lists model IDs, QuickChat offers the documented speeds for each model and the API checks project access on each request. Accelerated speeds cost more or use more of your plan. [Fast](https://developers.openai.com/api/docs/guides/fast-mode), [Ultrafast](https://developers.openai.com/api/docs/guides/ultrafast-mode)

### ChatGPT sign-in

Click **Continue with ChatGPT** and complete authorization in your system browser. QuickChat uses the documented public-client Sign in with ChatGPT flow for local personal/open-source apps. It does not reuse Codex credentials, need an API key, or call ChatGPT's private backend endpoints.

OAuth uses a loopback listener bound to `127.0.0.1`, a fresh state/nonce and PKCE challenge, and an issued per-account client ID. Identity tokens are checked against OpenAI's JWKS, issuer, audience, expiry, nonce, and returning account subject. Accounts, tokens, and the stable host ID are held in macOS Keychain. Refreshes are serialized and rotating tokens saved together. Sign-out attempts remote session revocation and clears local tokens while retaining the account registration.

Eligible requests use your ChatGPT plan or credits, subject to availability and usage limits. **Manage usage** in Settings opens ChatGPT's usage controls. There is no alternate billing fallback.

Sources: [sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in), [models and inference](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference), [session management](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions), [preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations), [web search](https://developers.openai.com/api/docs/guides/tools-web-search).

### OpenAI API key

1. **Get a project key** with permission to list models and create responses. Usage is billed to that API project. [Manage API keys](https://platform.openai.com/api-keys)
2. **Paste the key** into the masked field in Settings and click **Save and use key**. QuickChat lists the project's models before saving the key. A failed check leaves your current connection in place. [Model listing](https://developers.openai.com/api/reference/resources/models/methods/list)
3. **Choose a model** in the chat toolbar. Each chat remembers its model for each connection method. Choose a model that supports the Responses API and the features you use, such as screenshots or web search. [Model capabilities](https://developers.openai.com/api/docs/models)

The picker shows up to ten recognized public models available to your project. **More models** holds additional public choices. **Experimental** holds other IDs, including fine-tunes and new releases that QuickChat has yet to recognize. [Public model catalog](https://developers.openai.com/api/docs/models/all)

Use **Replace key…** to rotate the saved key or **Remove key** to delete it from this Mac. Removing the active key disconnects QuickChat until you choose a connection. Use **Manage keys** to revoke a key on the OpenAI Platform.

If an API request fails, QuickChat displays the explanation, HTTP status, error code, and request ID when available. It redacts the key from the error text. [API error codes](https://developers.openai.com/api/docs/guides/error-codes)

### Sending messages

Both methods stream Responses requests with `store: false`. Continuing a chat sends its conversation context and attached screenshots through the selected connection. A request counts as complete only after `response.completed`. Errors, partial responses, cancellation, and interrupted streams remain visible.

## Local data

Chats, unsent drafts, citations, and screenshots live in `~/Library/Application Support/QuickChat/`. Each chat is an atomic JSON file; images are separate PNGs. Directories use owner-only permissions, and data files use mode `0600`. This is local storage, not application-level encryption; normal macOS disk and account protections apply. Chat history is shared within this app across the saved accounts and is not synchronized with ChatGPT history.

Images are decoded into small thumbnails for display, while their original pixels are kept for model input. The window is retained between invocations and opening it never waits for a network request.

## Scope and validation

This first version supports text, pasted screenshots, local chat history, one response at a time, account/model selection, and hosted web search. It does not run shell commands or custom tools, read the selected text in other apps, synchronize history, or register itself to launch at login.

The test suite covers OAuth callback validation and PKCE, real RSA-signed identity verification and tampering, SSE framing and UTF-8, terminal stream failures, citation conversion, screenshot request replay, local persistence/recovery, and image-only native paste validation. Native paste tests require access to the macOS pasteboard service and use an isolated temporary pasteboard. `--demo` is an isolated UI preview with sample messages and simulated streaming; it does not use credentials or network calls and is not evidence of successful live inference.

See `VALIDATION.md` for the checks performed on the delivered build and any remaining limits.
