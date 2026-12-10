//
//  ReaderScript.swift
//  NewsFire
//
//  The article extractor that runs inside a hidden, script-less WKWebView.
//  It never mutates the page: it picks the main content element, then *rebuilds*
//  clean HTML from a tag/attribute whitelist, so the result contains no scripts,
//  event handlers, iframes or styles.
//
//  Evaluating it returns a JSON string: {"title": String?, "html": String?, "textLength": Int}
//

import Foundation

nonisolated enum ReaderScript {
    static let source: String = #"""
(function () {
  'use strict';

  var BASE = document.baseURI;

  function absolute(url) {
    try {
      var u = new URL(url, BASE);
      return (u.protocol === 'http:' || u.protocol === 'https:') ? u.href : null;
    } catch (e) { return null; }
  }

  function esc(s) {
    return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }
  function escAttr(s) {
    return esc(s).replace(/"/g, '&quot;');
  }

  function textOf(el) {
    return (el.textContent || '').replace(/\s+/g, ' ').trim();
  }

  var SKIP_TAGS = {
    script: 1, style: 1, noscript: 1, iframe: 1, frame: 1, object: 1, embed: 1,
    form: 1, nav: 1, aside: 1, footer: 1, header: 1, button: 1, input: 1,
    select: 1, textarea: 1, svg: 1, canvas: 1, dialog: 1, video: 1, audio: 1,
    template: 1, link: 1, meta: 1, source: 1, map: 1, menu: 1
  };
  var KEEP_TAGS = {
    p: 1, blockquote: 1, pre: 1, ul: 1, ol: 1, li: 1, h1: 1, h2: 1, h3: 1,
    h4: 1, h5: 1, h6: 1, figure: 1, figcaption: 1, table: 1, thead: 1,
    tbody: 1, tfoot: 1, tr: 1, th: 1, td: 1, hr: 1, dl: 1, dt: 1, dd: 1,
    em: 1, strong: 1, b: 1, i: 1, u: 1, code: 1, sup: 1, sub: 1, del: 1,
    ins: 1, mark: 1, small: 1, s: 1, cite: 1, abbr: 1, kbd: 1
  };
  var JUNK = /(^|[\s_-])(ad|ads|advert|advertisement|breadcrumb|breadcrumbs|comment|comments|cookie|footer|modal|newsletter|promo|related|share|sharing|social|sidebar|sponsor|sponsored|subscribe|popup|toolbar|paywall|byline-share|recommended|outbrain|taboola)([\s_-]|$)/i;
  var LINKY = { div: 1, ul: 1, ol: 1, section: 1, table: 1 };

  function isJunk(el) {
    var hint = (el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '');
    if (hint.trim() && JUNK.test(hint)) return true;
    var role = el.getAttribute && el.getAttribute('role');
    if (role === 'navigation' || role === 'banner' || role === 'complementary' || role === 'contentinfo') return true;
    if (el.getAttribute && el.getAttribute('aria-hidden') === 'true') return true;
    if (el.hidden) return true;
    return false;
  }

  function linkDensity(el) {
    var total = textOf(el).length;
    if (!total) return 0;
    var links = 0;
    var as = el.getElementsByTagName('a');
    for (var i = 0; i < as.length; i++) links += textOf(as[i]).length;
    return links / total;
  }

  function imageSource(img) {
    var candidates = [
      img.getAttribute('data-src'),
      img.getAttribute('data-lazy-src'),
      img.getAttribute('data-original'),
      img.getAttribute('src')
    ];
    var src = null;
    for (var i = 0; i < candidates.length; i++) {
      var c = candidates[i];
      if (c && c.indexOf('data:') !== 0) { src = c; break; }
    }
    if (!src) {
      var set = img.getAttribute('srcset') || img.getAttribute('data-srcset');
      if (set) {
        var parts = set.split(',');
        var last = parts[parts.length - 1].trim().split(/\s+/)[0];
        if (last) src = last;
      }
    }
    return src ? absolute(src) : null;
  }

  function build(node, isRoot) {
    var out = '';
    var children = node.childNodes;
    for (var i = 0; i < children.length; i++) {
      var child = children[i];

      if (child.nodeType === 3) { out += esc(child.nodeValue); continue; }
      if (child.nodeType !== 1) continue;

      var tag = child.tagName.toLowerCase();
      if (SKIP_TAGS[tag]) continue;
      if (isJunk(child)) continue;
      if (LINKY[tag] && textOf(child).length < 400 && linkDensity(child) > 0.5 && !child.querySelector('img')) continue;

      if (tag === 'br') { out += '<br>'; continue; }

      if (tag === 'img') {
        var w = parseInt(child.getAttribute('width') || '0', 10);
        var h = parseInt(child.getAttribute('height') || '0', 10);
        if ((w && w < 40) || (h && h < 40)) continue;       // tracking pixels, icons
        var src = imageSource(child);
        if (!src) continue;
        out += '<img src="' + escAttr(src) + '" alt="' + escAttr(child.getAttribute('alt') || '') + '">';
        continue;
      }

      if (tag === 'a') {
        var href = child.getAttribute('href');
        var inner = build(child, false);
        var abs = href ? absolute(href) : null;
        out += abs ? '<a href="' + escAttr(abs) + '">' + inner + '</a>' : inner;
        continue;
      }

      var inside = build(child, false);
      if (KEEP_TAGS[tag]) {
        out += '<' + tag + '>' + inside + '</' + tag + '>';
      } else {
        out += inside;      // div, section, span, picture, … : keep the content, drop the wrapper
      }
    }
    return out;
  }

  function pickContent() {
    var selectors = [
      '[itemprop="articleBody"]', 'article', '.post-content', '.entry-content',
      '.article-body', '.article-content', '.story-body', '.post-body',
      'main', '[role="main"]', '#content'
    ];
    var best = null, bestLen = 0;
    for (var s = 0; s < selectors.length; s++) {
      var found = document.querySelectorAll(selectors[s]);
      for (var i = 0; i < found.length; i++) {
        var len = textOf(found[i]).length;
        if (len > bestLen) { best = found[i]; bestLen = len; }
      }
      if (bestLen > 600) return best;
    }
    if (best && bestLen > 300) return best;

    // Fallback: score containers by the paragraphs they hold.
    var scores = new Map();
    var paragraphs = document.getElementsByTagName('p');
    for (var p = 0; p < paragraphs.length; p++) {
      var para = paragraphs[p];
      var t = textOf(para);
      if (t.length < 40) continue;
      var points = 1 + Math.min(3, Math.floor(t.length / 100)) + (t.split(',').length - 1) * 0.2;
      var parent = para.parentElement;
      if (parent) {
        scores.set(parent, (scores.get(parent) || 0) + points);
        if (parent.parentElement) scores.set(parent.parentElement, (scores.get(parent.parentElement) || 0) + points / 2);
      }
    }
    var top = null, topScore = 0;
    scores.forEach(function (score, el) {
      var adjusted = score * (1 - linkDensity(el));
      if (adjusted > topScore) { top = el; topScore = adjusted; }
    });
    return top || best || document.body;
  }

  var root = pickContent();
  var html = root ? build(root, true) : '';

  // Tidy up: empty paragraphs and runs of <br>.
  html = html.replace(/<(p|li|blockquote|figure|figcaption|h[1-6])>\s*<\/\1>/g, '')
             .replace(/(<br>\s*){3,}/g, '<br><br>');

  var plain = html.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim();

  var ogTitle = document.querySelector('meta[property="og:title"]');
  var title = (ogTitle && ogTitle.content) || document.title || null;

  return JSON.stringify({ title: title, html: plain.length >= 200 ? html : null, textLength: plain.length });
})();
"""#
}
