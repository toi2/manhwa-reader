// WEBTOON (www.webtoons.com), using only the official RSS feed of each series.
// WEBTOON's terms do not allow scraping its pages, so episodes open on its website.
function parseLink(text) {
  var m = /webtoons\.com\/([a-z-]+)\/([^\/?#\s]+)\/([^\/?#\s]+)\/[^\s]*[?&]title_no=(\d+)/i.exec(text);
  return m ? m[1].toLowerCase() + '/' + m[2] + '/' + m[3] + '?title_no=' + m[4] : null;
}
function address(id, page) { return 'https://www.webtoons.com/' + id.replace('?', '/' + page + '?'); }
function tag(xml, name) {
  var m = new RegExp('<' + name + '>([\\s\\S]*?)</' + name + '>').exec(xml);
  if (!m) return '';
  return m[1].replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, '$1').replace(/&lt;/g, '<').replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"').replace(/&#39;/g, "'").replace(/&amp;/g, '&').trim();
}
function feed(id) {
  var xml = http.get(address(id, 'rss'));
  var start = xml.indexOf('<item>');
  return {
    head: start < 0 ? xml : xml.slice(0, start),
    items: (xml.match(/<item>[\s\S]*?<\/item>/g) || []).map(function (x) { return x.replace(/<description>[\s\S]*?<\/description>/, ''); })
  };
}

var source = {
  popular: function () { return { items: [], hasNext: false }; },
  latest: function () { return { items: [], hasNext: false }; },
  // Finds a series by its link. Anything else has no results.
  search: function (query) {
    var id = parseLink(query);
    return { items: id ? [this.details(id)] : [], hasNext: false };
  },
  details: function (id) {
    var f = feed(id);
    var image = /<image>[\s\S]*?<\/image>/.exec(f.head);
    return {
      id: id,
      title: tag(f.head.replace(/<image>[\s\S]*?<\/image>/, ''), 'title') || 'WEBTOON series',
      cover: image ? tag(image[0], 'url') : null,
      author: f.items.length ? tag(f.items[0], 'author') : null,
      synopsis: tag(f.head, 'description'),
      genres: id.indexOf('/canvas/') > 0 ? ['Canvas'] : [id.split('/')[1].replace(/-/g, ' ')],
      webURL: address(id, 'list')
    };
  },
  // The feed holds the newest episodes only. Older ones are numbered links that WEBTOON itself
  // sends to the right page, so their real names are unknown until they are opened.
  chapters: function (id) {
    var recent = feed(id).items.map(function (x) {
      var link = tag(x, 'link');
      var number = /episode_no=(\d+)/.exec(link);
      var time = Date.parse(tag(x, 'pubDate'));
      return {
        id: number ? number[1] : link,
        name: tag(x, 'title'),
        // Titles restart at 1 every season. This number never does.
        number: number ? parseInt(number[1], 10) : 0,
        scanlator: 'WEBTOON',
        date: isNaN(time) ? null : time / 1000,
        externalURL: link
      };
    });
    var numbers = recent.map(function (c) { return c.number; }).filter(function (n) { return n > 0; });
    var first = numbers.length ? Math.min.apply(null, numbers) : 1;
    for (var n = first - 1; n >= 1; n--) {
      recent.push({
        id: String(n), name: 'Episode ' + n, number: n, scanlator: 'WEBTOON', placeholder: true,
        externalURL: address(id, 'episode-' + n + '/viewer') + '&episode_no=' + n
      });
    }
    return recent;
  },
  pages: function () { throw new Error('This episode opens on the WEBTOON website.'); }
};
