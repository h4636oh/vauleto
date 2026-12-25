// Renders the page to static HTML after `vite build`, so crawlers and the
// first paint get real content, then writes the files GitHub Pages needs.
import { readFileSync, rmSync, writeFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'

const dist = resolve('dist')
const { render } = await import(pathToFileURL(resolve('.ssr/entry-server.js')).href)
const { site } = await import(pathToFileURL(resolve('src/site.js')).href)

const template = readFileSync(resolve(dist, 'index.html'), 'utf8')
if (!template.includes('<!--app-->')) throw new Error('index.html is missing the <!--app--> marker')
const html = template.replace('<!--app-->', render())
writeFileSync(resolve(dist, 'index.html'), html)

// A stray URL under /vauleto/ lands on the page itself, marked noindex.
writeFileSync(
  resolve(dist, '404.html'),
  html.replace('<meta name="robots" content="index, follow, max-image-preview:large" />', '<meta name="robots" content="noindex" />'),
)

const today = new Date().toISOString().slice(0, 10)
writeFileSync(
  resolve(dist, 'sitemap.xml'),
  `<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
  <url><loc>${site.url}</loc><lastmod>${today}</lastmod><changefreq>monthly</changefreq><priority>1.0</priority></url>
</urlset>
`,
)
writeFileSync(resolve(dist, 'robots.txt'), `User-agent: *\nAllow: /\n\nSitemap: ${site.url}sitemap.xml\n`)
writeFileSync(resolve(dist, '.nojekyll'), '')

rmSync(resolve('.ssr'), { recursive: true, force: true })
console.log(`prerendered ${(html.length / 1024).toFixed(1)} KiB of HTML`)
