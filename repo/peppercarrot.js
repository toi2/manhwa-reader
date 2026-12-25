// Pepper&Carrot by David Revoy (www.peppercarrot.com), licensed CC BY 4.0.
var BASE = 'https://www.peppercarrot.com';

function episodes() { return http.json(BASE + '/0_sources/episodes-v1.json'); }
function folder(name) { return BASE + '/0_sources/' + name + '/low-res/'; }

var source = {
  popular: function () {
    var list = episodes();
    return { items: [this.info(list)], hasNext: false };
  },
  latest: function () { return this.popular(); },
  search: function (query) {
    var q = query.toLowerCase().replace(/[^a-z]/g, '');
    var hit = q.length > 2 && 'pepperandcarrotpeppercarrotdavidrevoy'.indexOf(q) >= 0;
    return hit ? this.popular() : { items: [], hasNext: false };
  },
  details: function () { return this.info(episodes()); },
  info: function (list) {
    return {
      id: 'pepper-and-carrot',
      title: 'Pepper&Carrot',
      altTitles: ['Pepper and Carrot'],
      cover: folder(list[0].name) + list[0].pages.cover,
      author: 'David Revoy',
      artist: 'David Revoy',
      synopsis: 'A comic about Pepper, a young witch, and her cat, Carrot. They live in a fantasy universe of potions, magic and creatures.\n\nFree and open webcomic by David Revoy, licensed CC BY 4.0.',
      genres: ['Fantasy', 'Comedy', 'Webcomic'],
      status: 'ongoing',
      webURL: BASE
    };
  },
  chapters: function () {
    return episodes().map(function (e) {
      var match = /^ep(\d+)_(.*)$/.exec(e.name) || [null, '0', e.name];
      var number = parseInt(match[1], 10);
      return { id: e.name, name: 'Episode ' + number + ': ' + match[2].replace(/-/g, ' '), number: number, scanlator: 'David Revoy' };
    }).reverse();
  },
  pages: function (id) {
    var episode = episodes().filter(function (e) { return e.name === id; })[0];
    if (!episode) throw new Error('Episode not found');
    var p = episode.pages;
    var numbers = Object.keys(p).filter(function (k) { return /^\d+$/.test(k); }).sort(function (a, b) { return a - b; });
    var files = [p.title].concat(numbers.map(function (k) { return p[k]; }), [p.credits]).filter(Boolean);
    return files.map(function (f) { return { url: folder(id) + 'en_' + f }; });
  }
};
