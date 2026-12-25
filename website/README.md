# Vauleto website

The landing page at <https://vauleto.h4636oh.com/>. Vite, React and
Tailwind CSS v4, prerendered to static HTML at build time and deployed to
GitHub Pages by [`.github/workflows/website.yml`](../.github/workflows/website.yml)
on every push to `main` that touches `website/`.

```sh
npm install
npm run dev       # http://localhost:5173/
npm run build     # dist/: prerendered index.html, 404.html, sitemap.xml, robots.txt
npm run preview
```

- **Copy, links and SEO** live in [`src/site.js`](src/site.js). Titles, meta
  tags, Open Graph and JSON-LD are generated from it in `vite.config.js`.
- **Phone screens** are not screenshots: `src/phone/` is an HTML replica of
  the app (themeable with any palette from `src/palettes.js`, which mirrors
  `app/lib/theme/palettes.dart`), animated with CSS.
- **Icons** are made from `../extension/icons/icon.svg` with `npm run images`
  (needs ImageMagick).
- **Social card** `public/og.png` is rendered from `scripts/og.html` with
  `npm run og` (needs Google Chrome).
- **Base path** defaults to `/`. Set `BASE_PATH` to build for a different
  path, and change `site.url` to match.

One-time setup:

- In the repository's **Settings › Pages**, set **Source** to **GitHub
  Actions** and **Custom domain** to `vauleto.h4636oh.com`.
- At the DNS host, add a `CNAME` record from `vauleto` to `h4636oh.github.io`.

Fonts: Outfit, Fraunces and IBM Plex Mono (SIL Open Font License).
