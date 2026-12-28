# Cohors Documentation Website

This Next.js site uses Fumadocs to present customer-facing Markdown content from
[`content/docs/`](./content/docs/). The repository's [`../docs/`](../docs/) folder
is reserved for development notes, plans, and draft material.
The shared hero and logo assets in [`../.github/`](../.github/) are copied into
`public/` so they can be included in the static Pages export.

## Requirements

- Node.js `^22.15.0 || >=23.5.0`
- npm

## Development

From this directory, install dependencies and start the development server:

```sh
npm install
npm run dev
```

Open [http://localhost:3000](http://localhost:3000). Documentation pages are
available under `/en/docs` and `/pt-br/docs`, and the built-in search is available from the docs
navigation (or with `Ctrl+K` / `Cmd+K`).

## Validation and production

```sh
npm run typecheck
npm test
npm run build
npm run start
```

The changelog page (`/<lang>/changelog`) reads the GitHub releases of
`rluders/cohors` at build time (`lib/changelog.ts`). Set `GITHUB_TOKEN` to
authenticate the request; the Pages workflow passes its own token. Without a
token the request uses GitHub's unauthenticated limit of 60 requests per hour
per IP address. If the request fails, for example with
`API rate limit exceeded`, the build fails with that error instead of
publishing an empty changelog. Build with a token in that case:

```sh
GITHUB_TOKEN=$(gh auth token) npm run build
```

Pushes to `main` deploy the website to GitHub Pages through
`.github/workflows/website-pages.yml`. The workflow builds a static export for
the `/cohors` repository URL; local builds retain the standard Next.js
production server behavior.

### Static export for GitHub Pages

The static export is switched on by the `GITHUB_PAGES` environment variable,
which the Pages workflow sets to `'true'` for its build step. When it is `true`,
`next.config.mjs` adds:

- `output: 'export'`, so `next build` writes plain HTML, CSS, JS and static
  route files to `website/out` instead of preparing a Node.js server;
- `basePath: '/cohors'`, because the site is served from
  `https://<owner>.github.io/cohors/`, not from the domain root;
- `trailingSlash: true`, so each page is written as `<route>/index.html`,
  which GitHub Pages serves for `<route>/`;
- `images: { unoptimized: true }`, because the default image optimizer needs
  a server.

The same variable is read in the app code. `basePath` only prefixes
`next/link` and router URLs, so the shared assets, the search endpoint
(`/cohors/api/search`), and the `llms.mdx` page URLs and OG image URLs built
in `lib/source.ts` add `/cohors` themselves. Without `GITHUB_PAGES`, none of this
applies and the site builds for `npm run start` at the root path.

To preview the export locally, build it and serve `out/` under `/cohors`.
`npm run start` cannot serve a static export:

```sh
GITHUB_PAGES=true npm run build
mkdir -p /tmp/cohors-pages && ln -sfn "$PWD/out" /tmp/cohors-pages/cohors
python3 -m http.server 8000 --directory /tmp/cohors-pages
```

Then open <http://localhost:8000/cohors/>. Any static file server works if it
serves `out/` at the `/cohors/` path.

A static export has no server at request time. The
[Next.js static export guide](https://nextjs.org/docs/app/guides/static-exports#unsupported-features)
(also in `node_modules/next/dist/docs/app/guides/static-exports.md`) lists
what that rules out. For this site it matters most for route handlers. They
only support `GET`, must be marked `export const dynamic = 'force-static'`, and
cannot read the incoming `Request`. So every handler in `app/` (search,
`llms.txt`, `llms-full.txt`, the `llms.mdx` pages and the OG images) runs once
at build time, and dynamic segments need `generateStaticParams()`. The search
route serves the whole index as a static file (`search.staticGET`), and the
search runs in the browser. Redirects, rewrites, custom headers, proxy (middleware) and Server
Actions are not available on the published site either.

Fumadocs reads `content/docs/` from `lib/source.ts`. Add or update published
guides there, and keep internal development material out of the website content
tree. Relative links between Markdown pages are rewritten to their corresponding
documentation routes, in the reader's language, only when they name the source file:
write `[Navigation](./navigation.mdx)`, not `[Navigation](./navigation)`. The site is exported
with trailing slashes, so a suffixless relative link resolves one level too deep and 404s. A
Portuguese page links to the English file name too (`./navigation.mdx`); the twin is picked
automatically. `tools/ci/check-docs.py` enforces this.

Markdown `mermaid` code fences are rendered as diagrams in the documentation. Use flowchart,
sequence, state and pie diagrams; do not use the experimental C4 types (their labels overlap),
and write `#` in a label as `#35;` (for example `C#35;`), or Mermaid cuts the label at it.

Page order is set in `content/docs/meta.json`. Every page has a Portuguese twin
(`<page>.pt-br.md`, `<page>.pt-br.mdx`); update both in the same change. Where a folder has a
`meta.pt-br.json`, it lists the same pages as its `meta.json` (only the `---Title---` separators are
translated); a pt-br reader sees the English page until its twin exists.

`tools/ci/check-docs.py` enforces the twins. It fails on an English page without its twin, on a
`.pt-br` page without its English page, and on a `meta.json`/`meta.pt-br.json` pair that lists
different pages. The pages that had no twin when the check was added are listed, one path per line, in
[`tools/ci/pt-br-pending.txt`](../tools/ci/pt-br-pending.txt). The list only shrinks: a new page
ships with its twin, and the check fails on a path that the list on the base branch does not have
(in a pull request, `origin/<base>`; locally `upstream/main` or `origin/main`). It also fails while a
listed page has its twin or no longer exists, so the change that adds a twin also removes its line.
The translation batches empty the list. From the repository root, `python3 tools/ci/test_check_docs.py`
tests the check.
