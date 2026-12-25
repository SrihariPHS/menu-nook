# Nook's website

The page at [nook.inkwork.studio](https://nook.inkwork.studio): what Nook does, with working copies of its notch, pages and tools.

```bash
npm install
npm run dev      # http://localhost:5173
npm run build    # static site in dist/
```

- `src/nook/` ports the app's own geometry, springs and search (`hood.ts` follows `Motion.swift` and the notch's shape).
- `src/components/nook/` draws the notch's pages from the same parts as the app: wells, hood buttons, lens pickers.
- `src/sections/` is the page, top to bottom.
- `src/nook/pages.ts` holds a few pages of each public-domain book on the shelf, cut from Project Gutenberg's texts.
- Music on the page is public domain or CC-licensed; the credits are in the footer.

It's published to GitHub Pages from the `gh-pages` branch.
