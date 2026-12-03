# CodeShape for KOReader

**Read prose like code on Kindle, Kobo, and any KOReader e-ink device.**

A pure-Lua, offline [KOReader](https://koreader.rocks/) plugin inspired by [codeshape.vercel.app](https://codeshape.vercel.app/). It breaks dense prose paragraphs into one clause per line with indented subordinate clauses, pulls long parenthetical asides onto their own comment lines, and applies **black-and-white e-ink typographic emphasis** designed specifically for monochrome 300-PPI screens.

---

## Features

- **Whole-Book EPUB Reshaping (Non-Destructive):**
  - Open any EPUB and tap **Tools → CodeShape → Reshape this EPUB & open**.
  - Reshapes prose `<p>` paragraphs across every chapter while preserving images, tables, code blocks, chapter headings, footnote/TOC anchor `id`s, and cover art.
  - Saves a copy right beside your original book as `CodeShape - <BookName>.epub` (with matching `CodeShape - ` book title metadata), so it shows up cleanly in your library and can be deleted like any other book whenever you're done with it. Your original file is never modified.
  - Switches between **Original ↔ CodeShape** at your exact reading percentage.
- **Quick Popup Mode (Works on EPUB, PDF, DjVu, TXT, MD):**
  - Highlight any dense paragraph and tap **CodeShape** in the selection dialog.
  - Or tap **Tools → CodeShape → CodeShape this page (popup)** (also assignable to any KOReader gesture via **Gesture Manager**!).
  - Toggle line width (`Narrow / Normal / Wide`), B&W emphasis, and monospace font live right inside the popup.
- **100% Offline & Lightweight:**
  - Pure LuaJIT using KOReader's built-in `ffi/archiver` and `ScrollHtmlWidget` — zero external binaries or network calls.

---

## Black & White E-Ink Typographic Mapping

Because e-ink displays are monochrome, CodeShape translates semantic syntax roles into crisp typographic cues:

| Prose Element | Examples | B&W E-Ink Style |
|---|---|---|
| Subordinate / indented clauses | `because`, `although`, `which`, commas, `—` | Indented line + subtle vertical indent guide (`border-left`) |
| **Negations** | `not`, `never`, `cannot`, `without` | **Bold + underline** (never miss a meaning flip) |
| **Clause joiners & adverbs** | `and`, `but`, `because`, `however` | **Bold** |
| **Parenthetical asides** | `(14+ characters inside parens)` | Own indented line in **gray *italic*** (like `// comments`) |
| **Quoted speech** | `"quoted"`, `“smart quotes”` | *Italic* |
| **Acronyms** | `ADHD`, `API`, `NASA` | **Bold** with slight letter spacing |
| **Proper names** | Mid-sentence capitalized names | Small-caps |
| **Numbers & units** | `120`, `3.5%`, `$40` | **Bold monospace** |

---

## Installation

1. Download `codeshape.koplugin.zip` from Releases (or clone this repo).
2. Copy the `codeshape.koplugin/` folder into your KOReader plugins directory:
   - **Kindle:** `/mnt/us/koreader/plugins/codeshape.koplugin/`
   - **Kobo:** `.adds/koreader/plugins/codeshape.koplugin/`
   - **Android:** `koreader/plugins/codeshape.koplugin/`
3. Restart KOReader.
4. Open a book and go to **Tools → CodeShape** (or highlight any text and tap **CodeShape**).

---

## Testing & Packaging

Requires `luajit`, `zip`, and `python3`:

```bash
# Run unit tests + strict XML + full EPUB round-trip verification
luajit tests/run_tests.lua

# Check LuaJIT bytecode syntax of all plugin files
for f in codeshape.koplugin/*.lua; do luajit -bl "$f" >/dev/null; done

# Build release zip
bash tools/build-release.sh
```

---

## Credits & License

- Created as a KOReader e-ink port of [**codeshape**](https://codeshape.vercel.app/) by **Josh Oynick** ([@oynickj](https://x.com/oynickj)), inspired by **Nate McGrady**'s ([@natemcgrady](https://x.com/natemcgrady)) observation on reading prose like code.
- Licensed under the [MIT License](LICENSE).
