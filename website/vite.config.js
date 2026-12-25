import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'
import { defineConfig } from 'vite'

// Served as a GitHub Pages project site: https://<user-domain>/vauleto/
const base = process.env.BASE_PATH ?? '/vauleto/'

const esc = (v) => String(v).replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;')

/** Writes title, meta, Open Graph and JSON-LD into index.html from src/site.js. */
function seoHead() {
  return {
    name: 'seo-head',
    async transformIndexHtml(html) {
      const { site, faqs } = await import(pathToFileURL(resolve('src/site.js')).href)
      const image = new URL(site.ogImage, site.url).href
      const ld = [
        {
          '@context': 'https://schema.org',
          '@type': 'SoftwareApplication',
          name: site.name,
          description: site.description,
          url: site.url,
          image,
          applicationCategory: 'UtilitiesApplication',
          applicationSubCategory: 'Document wallet',
          operatingSystem: `Android ${site.minAndroid}+`,
          softwareVersion: site.version,
          downloadUrl: site.releases,
          license: 'https://www.gnu.org/licenses/gpl-3.0.html',
          isAccessibleForFree: true,
          offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
          author: { '@type': 'Person', name: site.author, url: site.authorUrl },
          codeRepository: site.repo,
        },
        {
          '@context': 'https://schema.org',
          '@type': 'FAQPage',
          mainEntity: faqs.map((f) => ({
            '@type': 'Question',
            name: f.q,
            acceptedAnswer: { '@type': 'Answer', text: f.a },
          })),
        },
      ]
      const head = `
    <title>${esc(site.title)}</title>
    <meta name="description" content="${esc(site.description)}" />
    <meta name="keywords" content="${esc(site.keywords.join(', '))}" />
    <meta name="author" content="${esc(site.author)}" />
    <meta name="robots" content="index, follow, max-image-preview:large" />
    <link rel="canonical" href="${esc(site.url)}" />
    <meta name="theme-color" content="${site.themeColor.light}" media="(prefers-color-scheme: light)" />
    <meta name="theme-color" content="${site.themeColor.dark}" media="(prefers-color-scheme: dark)" />
    <meta property="og:type" content="website" />
    <meta property="og:site_name" content="${esc(site.name)}" />
    <meta property="og:title" content="${esc(site.title)}" />
    <meta property="og:description" content="${esc(site.description)}" />
    <meta property="og:url" content="${esc(site.url)}" />
    <meta property="og:image" content="${esc(image)}" />
    <meta property="og:image:width" content="1200" />
    <meta property="og:image:height" content="630" />
    <meta property="og:image:alt" content="Vauleto, an encrypted document wallet for Android" />
    <meta property="og:locale" content="en_GB" />
    <meta name="twitter:card" content="summary_large_image" />
    <meta name="twitter:title" content="${esc(site.title)}" />
    <meta name="twitter:description" content="${esc(site.description)}" />
    <meta name="twitter:image" content="${esc(image)}" />
    <script type="application/ld+json">${JSON.stringify(ld).replaceAll('<', '\\u003c')}</script>`
      return html.replace('<!--seo-->', head)
    },
  }
}

export default defineConfig({
  base,
  plugins: [react(), tailwindcss(), seoHead()],
  build: { target: 'es2022', cssMinify: 'lightningcss' },
})
