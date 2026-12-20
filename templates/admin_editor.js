// Dependency-free WYSIWYG editor for SeedPress admin forms.
// Edits rendered HTML in a contenteditable area and submits safe Markdown in
// the hidden textarea named "body". The server stores Markdown and renders it
// back to sanitized HTML on public pages.
(function () {
  'use strict';

  var textarea = document.getElementById('body-input');
  var editor = document.getElementById('wysiwyg');
  var toolbar = document.getElementById('editor-toolbar');
  if (!textarea || !editor) return;
  var msgUrl = editor.getAttribute('data-msg-url') || 'Invalid URL. Use https://, http://, /, # or mailto:.';
  var msgMedia = editor.getAttribute('data-msg-media') || 'Invalid URL. Use https://, http://, / or /media/....';
  var msgLink = editor.getAttribute('data-msg-link') || 'Link URL (https://..., /page or mailto:...)';
  var msgImage = editor.getAttribute('data-msg-image') || 'Image URL (use /media/... or https://...)';
  var msgAlt = editor.getAttribute('data-msg-alt') || 'Image alternative text (alt):';

  function safeUrl(url) {
    if (typeof url !== 'string') return false;
    url = url.trim();
    if (!url || url.length > 2000) return false;
    if (/["'<> ]/.test(url)) return false;
    return /^(https?:\/\/|mailto:|\/|#)/.test(url);
  }

  function isBlockStart(line) {
    return /^(#{1,6}\s+|```|[-*]\s+|\d+\.\s+|>\s?|---$|\*\*\*$)/.test(line);
  }

  function parseInline(text, parent, depth) {
    if (depth > 5) {
      parent.appendChild(document.createTextNode(text));
      return;
    }
    var i = 0;
    var buf = '';
    function flush() {
      if (buf) {
        parent.appendChild(document.createTextNode(buf));
        buf = '';
      }
    }
    while (i < text.length) {
      var ch = text[i];
      if (ch === '`') {
        var closeCode = text.indexOf('`', i + 1);
        if (closeCode > i + 1) {
          flush();
          var code = document.createElement('code');
          code.textContent = text.slice(i + 1, closeCode);
          parent.appendChild(code);
          i = closeCode + 1;
          continue;
        }
      }
      if (ch === '*' && text[i + 1] === '*') {
        var closeStrong = text.indexOf('**', i + 2);
        if (closeStrong > i + 2) {
          flush();
          var strong = document.createElement('strong');
          parseInline(text.slice(i + 2, closeStrong), strong, depth + 1);
          parent.appendChild(strong);
          i = closeStrong + 2;
          continue;
        }
      }
      if (ch === '*') {
        var closeEm = text.indexOf('*', i + 1);
        if (closeEm > i + 1) {
          flush();
          var em = document.createElement('em');
          parseInline(text.slice(i + 1, closeEm), em, depth + 1);
          parent.appendChild(em);
          i = closeEm + 1;
          continue;
        }
      }
      if (ch === '!' && text[i + 1] === '[') {
        var imgCloseLabel = text.indexOf(']', i + 2);
        if (imgCloseLabel > i + 2 && text[imgCloseLabel + 1] === '(') {
          var imgCloseUrl = text.indexOf(')', imgCloseLabel + 2);
          if (imgCloseUrl > imgCloseLabel + 2) {
            var imgUrl = text.slice(imgCloseLabel + 2, imgCloseUrl);
            if (safeUrl(imgUrl)) {
              flush();
              var img = document.createElement('img');
              img.setAttribute('src', imgUrl.trim());
              img.setAttribute('alt', text.slice(i + 2, imgCloseLabel));
              parent.appendChild(img);
              i = imgCloseUrl + 1;
              continue;
            }
          }
        }
      }
      if (ch === '[') {
        var closeLabel = text.indexOf(']', i + 1);
        if (closeLabel > i + 1 && text[closeLabel + 1] === '(') {
          var closeUrl = text.indexOf(')', closeLabel + 2);
          if (closeUrl > closeLabel + 2) {
            var url = text.slice(closeLabel + 2, closeUrl);
            if (safeUrl(url)) {
              flush();
              var link = document.createElement('a');
              link.setAttribute('href', url.trim());
              parseInline(text.slice(i + 1, closeLabel), link, depth + 1);
              parent.appendChild(link);
              i = closeUrl + 1;
              continue;
            }
          }
        }
      }
      buf += ch;
      i += 1;
    }
    flush();
  }

  function markdownToFragment(markdown) {
    var fragment = document.createDocumentFragment();
    var lines = (markdown || '').replace(/\r\n?/g, '\n').split('\n');
    var i = 0;
    while (i < lines.length) {
      var line = lines[i].trim();
      if (!line) {
        i += 1;
        continue;
      }
      if (/^```/.test(line)) {
        i += 1;
        var codeLines = [];
        while (i < lines.length && !/^```/.test(lines[i].trim())) {
          codeLines.push(lines[i]);
          i += 1;
        }
        if (i < lines.length) i += 1;
        var pre = document.createElement('pre');
        var codeEl = document.createElement('code');
        codeEl.textContent = codeLines.join('\n');
        pre.appendChild(codeEl);
        fragment.appendChild(pre);
        continue;
      }
      var heading = line.match(/^(#{1,6})\s+(.*)$/);
      if (heading) {
        var level = Math.min(heading[1].length, 4);
        var h = document.createElement('h' + level);
        parseInline(heading[2], h, 0);
        fragment.appendChild(h);
        i += 1;
        continue;
      }
      if (line === '---' || line === '***') {
        fragment.appendChild(document.createElement('hr'));
        i += 1;
        continue;
      }
      if (/^[-*]\s+/.test(line)) {
        var ul = document.createElement('ul');
        while (i < lines.length) {
          var ulLine = lines[i].trim();
          if (!/^[-*]\s+/.test(ulLine)) break;
          var li = document.createElement('li');
          parseInline(ulLine.replace(/^[-*]\s+/, ''), li, 0);
          ul.appendChild(li);
          i += 1;
        }
        fragment.appendChild(ul);
        continue;
      }
      if (/^\d+\.\s+/.test(line)) {
        var ol = document.createElement('ol');
        while (i < lines.length) {
          var olLine = lines[i].trim();
          if (!/^\d+\.\s+/.test(olLine)) break;
          var oli = document.createElement('li');
          parseInline(olLine.replace(/^\d+\.\s+/, ''), oli, 0);
          ol.appendChild(oli);
          i += 1;
        }
        fragment.appendChild(ol);
        continue;
      }
      if (/^>\s?/.test(line)) {
        var bq = document.createElement('blockquote');
        var bp = document.createElement('p');
        var firstQuote = true;
        while (i < lines.length && /^>/.test(lines[i].trim())) {
          var qt = lines[i].trim().replace(/^>\s?/, '');
          if (!firstQuote) bp.appendChild(document.createElement('br'));
          parseInline(qt, bp, 0);
          firstQuote = false;
          i += 1;
        }
        bq.appendChild(bp);
        fragment.appendChild(bq);
        continue;
      }
      var p = document.createElement('p');
      var first = true;
      while (i < lines.length) {
        var cur = lines[i].trim();
        if (!cur) break;
        if (!first && isBlockStart(cur)) break;
        if (!first) p.appendChild(document.createElement('br'));
        parseInline(cur, p, 0);
        first = false;
        i += 1;
      }
      if (!first) fragment.appendChild(p);
    }
    return fragment;
  }

  function inlineChildren(node) {
    var out = '';
    for (var child = node.firstChild; child; child = child.nextSibling) {
      out += serializeInline(child);
    }
    return out;
  }

  function serializeInline(node) {
    if (node.nodeType === 3) {
      return node.nodeValue.replace(/\u00a0/g, ' ');
    }
    if (node.nodeType !== 1) return '';
    var tag = node.tagName.toLowerCase();
    if (tag === 'br') return '\n';
    if (tag === 'strong' || tag === 'b') {
      var strongInner = inlineChildren(node);
      return strongInner.trim() ? '**' + strongInner + '**' : strongInner;
    }
    if (tag === 'em' || tag === 'i') {
      var emInner = inlineChildren(node);
      return emInner.trim() ? '*' + emInner + '*' : emInner;
    }
    if (tag === 'code') {
      return '`' + node.textContent + '`';
    }
    if (tag === 'a') {
      var href = node.getAttribute('href') || '';
      var label = inlineChildren(node) || href;
      return href ? '[' + label + '](' + href + ')' : label;
    }
    if (tag === 'img') {
      var src = node.getAttribute('src') || '';
      var alt = node.getAttribute('alt') || '';
      return '![' + alt + '](' + src + ')';
    }
    return inlineChildren(node);
  }

  function serializeBlocks(root) {
    var blocks = [];
    var inlineBuf = '';
    function flushInline() {
      var text = inlineBuf.replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
      if (text) blocks.push(text);
      inlineBuf = '';
    }
    var blocksTags = { div: true, p: true, h1: true, h2: true, h3: true, h4: true, ul: true, ol: true, blockquote: true, pre: true };
    for (var child = root.firstChild; child; child = child.nextSibling) {
      if (child.nodeType === 3) {
        inlineBuf += serializeInline(child);
        continue;
      }
      if (child.nodeType !== 1) continue;
      var tag = child.tagName.toLowerCase();
      if (tag === 'h1' || tag === 'h2' || tag === 'h3' || tag === 'h4') {
        flushInline();
        var headingInner = inlineChildren(child).trim().replace(/\s*\n+\s*/g, ' ');
        if (headingInner) blocks.push('#'.repeat(parseInt(tag.charAt(1), 10)) + ' ' + headingInner);
      } else if (tag === 'ul' || tag === 'ol') {
        flushInline();
        var lines = [];
        var number = 1;
        for (var item = child.firstChild; item; item = item.nextSibling) {
          if (item.nodeType !== 1 || item.tagName.toLowerCase() !== 'li') continue;
          var itemInner = inlineChildren(item).trim().replace(/\s*\n+\s*/g, ' ');
          if (!itemInner) continue;
          lines.push((tag === 'ol' ? (number++) + '. ' : '- ') + itemInner);
        }
        if (lines.length) blocks.push(lines.join('\n'));
      } else if (tag === 'blockquote') {
        flushInline();
        var quoteInner = inlineChildren(child).trim();
        if (quoteInner) {
          blocks.push(quoteInner.split('\n').map(function (l) { return '> ' + l; }).join('\n'));
        }
      } else if (tag === 'pre') {
        flushInline();
        blocks.push('```\n' + child.textContent.replace(/\n$/, '') + '\n```');
      } else if (tag === 'p' || tag === 'div') {
        var hasBlockChild = false;
        for (var sub = child.firstChild; sub; sub = sub.nextSibling) {
          if (sub.nodeType === 1 && blocksTags[sub.tagName.toLowerCase()]) {
            hasBlockChild = true;
            break;
          }
        }
        if (hasBlockChild) {
          flushInline();
          var nested = serializeBlocks(child);
          if (nested) blocks.push(nested);
        } else {
          flushInline();
          var pInner = inlineChildren(child).trim();
          if (pInner) blocks.push(pInner);
        }
      } else if (tag === 'br') {
        inlineBuf += '\n';
      } else {
        inlineBuf += serializeInline(child);
      }
    }
    flushInline();
    return blocks.join('\n\n');
  }

  function sync() {
    textarea.value = serializeBlocks(editor).trim();
  }

  function load() {
    editor.replaceChildren(markdownToFragment(textarea.value));
  }

  if (toolbar) {
    toolbar.addEventListener('mousedown', function (event) {
      if (event.target.closest('button')) event.preventDefault();
    });
    toolbar.addEventListener('click', function (event) {
      var button = event.target.closest('button[data-cmd]');
      if (!button) return;
      event.preventDefault();
      var command = button.getAttribute('data-cmd');
      var arg = button.getAttribute('data-arg') || null;
      editor.focus();
      if (command === 'link') {
        var url = window.prompt(msgLink);
        if (url === null) return;
        if (!safeUrl(url)) {
          var ed = document.getElementById('wysiwyg');
          window.alert(msgUrl);
          return;
        }
        document.execCommand('createLink', false, url.trim());
      } else if (command === 'image') {
        var imgUrl = window.prompt(msgImage);
        if (imgUrl === null) return;
        if (!safeUrl(imgUrl)) {
          var ed = document.getElementById('wysiwyg');
          window.alert(msgMedia);
          return;
        }
        var imgAlt = window.prompt(msgAlt) || '';
        document.execCommand('insertHTML', false, '<img src="' + imgUrl.trim().replace(/"/g, '&quot;') + '" alt="' + imgAlt.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;') + '">');
      } else if (command === 'formatBlock') {
        document.execCommand('formatBlock', false, arg);
      } else {
        document.execCommand(command, false, arg);
      }
      sync();
    });
  }

  editor.addEventListener('input', sync);
  var form = editor.closest('form');
  if (form) form.addEventListener('submit', sync);

  load();
  sync();
})();
