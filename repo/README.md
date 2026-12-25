# Source plugins

`index.json` lists the plugins the app can install. Add a repository in **Browse > Extensions** by pasting the web address of its `index.json`.

Only make plugins for sites whose rules allow it.

## JavaScript plugin (`"type": "js"`)

Define a global `source` object. `peppercarrot.js` is a working example.

| Function | Returns |
|---|---|
| `popular(page)`, `latest(page)`, `search(query, page)` | `{ items: [manga], hasNext: bool }` |
| `details(mangaId)` | `manga` |
| `chapters(mangaId)` | `[chapter]`, newest first |
| `pages(chapterId)` | `[{ url, headers? }]` |

- `manga`: `id`, `title`, and optionally `altTitles`, `cover`, `author`, `artist`, `synopsis`, `genres`, `status`, `webURL`, `malID`
- `chapter`: `id`, `name`, and optionally `number`, `scanlator`, `date` (seconds since 1970), `externalURL`, `placeholder` (true when only the number is known)

Helpers: `http.get(url, headers)`, `http.post(url, body, headers)`, `http.json(url, headers)`, `html.select(text, css)`, `html.first(text, css)`. HTML results have `text`, `html` and `attr`. Requests are blocking, so there is no need for promises.

## JSON plugin (`"type": "json"`)

For simple sites, describe the pages with CSS selectors. `"h3 a"` reads text, `"img@src"` reads an attribute, and `"@href"` reads the matched item itself.

```json
{
  "baseUrl": "https://example.com",
  "popular": { "url": "/popular?page={page}", "item": ".card", "link": "a@href", "title": "h3", "cover": "img@src", "next": ".next" },
  "search": { "url": "/search?q={query}&page={page}", "item": ".card", "link": "a@href", "title": "h3", "cover": "img@src" },
  "details": { "title": "h1", "cover": ".cover img@src", "author": ".author", "synopsis": ".summary", "genres": ".tag", "status": ".status" },
  "chapters": { "item": ".chapter", "link": "a@href", "name": "a", "oldestFirst": false },
  "pages": { "image": ".page img@src" }
}
```
