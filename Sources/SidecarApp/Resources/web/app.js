/* Message surface for Notionalia.
 *
 * Streaming rule (plan §4): deltas only update a plain-text node. Markdown,
 * highlight.js and KaTeX run when Swift says the block is final (text.ended or
 * 300 ms idle), never per delta. */
(function () {
  'use strict';

  var md = window.markdownit({
    html: false,
    linkify: true,
    breaks: true,
    typographer: false
  });

  var LANG_ALIAS = {
    js: 'javascript', jsx: 'javascript', ts: 'typescript', tsx: 'typescript',
    py: 'python', rb: 'ruby', sh: 'bash', zsh: 'bash', shell: 'bash',
    yml: 'yaml', md: 'markdown', rs: 'rust', kt: 'kotlin', cs: 'csharp'
  };

  function esc(value) {
    return String(value)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;');
  }

  function langOf(info) {
    var raw = (info || '').trim().split(/\s+/)[0].toLowerCase();
    return LANG_ALIAS[raw] || raw;
  }

  // A fenced code block or the raw text around one.
  function splitFences(text) {
    var lines = text.split('\n');
    var parts = [];
    var buffer = [];
    var marker = null;
    function push(fence) {
      if (buffer.length) parts.push({ fence: fence, text: buffer.join('\n') });
      buffer = [];
    }
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      var m = line.match(/^\s*(`{3,}|~{3,})/);
      if (!marker && m) {
        push(false);
        marker = m[1].charAt(0);
        buffer.push(line);
        continue;
      }
      if (marker && m && m[1].charAt(0) === marker) {
        buffer.push(line);
        push(true);
        marker = null;
        continue;
      }
      buffer.push(line);
    }
    if (buffer.length) parts.push({ fence: marker !== null, text: buffer.join('\n') });
    return parts;
  }

  // Replace math with placeholders outside code, so markdown-it and KaTeX
  // never fight over `$` inside code spans.
  function maskMath(text) {
    var parts = splitFences(text);
    var math = [];
    var codes = [];
    var out = '';
    for (var p = 0; p < parts.length; p++) {
      var part = parts[p];
      if (part.fence) { out += part.text + '\n'; continue; }
      var seg = part.text;
      seg = seg.replace(/`[^`\n]+`/g, function (m) {
        codes.push(m);
        return '@@CODE' + (codes.length - 1) + '@@';
      });
      seg = seg.replace(/\$\$([\s\S]+?)\$\$/g, function (_, tex) {
        math.push({ tex: tex.trim(), display: true });
        return '\n@@MATH' + (math.length - 1) + '@@\n';
      });
      seg = seg.replace(/(^|[^\\$])\$([^\n$]+?)\$/g, function (_, pre, tex) {
        math.push({ tex: tex.trim(), display: false });
        return pre + '@@MATH' + (math.length - 1) + '@@';
      });
      seg = seg.replace(/@@CODE(\d+)@@/g, function (_, i) { return codes[Number(i)]; });
      out += seg + '\n';
    }
    return { text: out, math: math };
  }

  function renderMath(src) {
    var masked = maskMath(src);
    var html = md.render(masked.text);
    if (!masked.math.length) return html;
    html = html.replace(/@@MATH(\d+)@@/g, function (whole, i) {
      var item = masked.math[Number(i)];
      if (!item) return whole;
      if (window.katex) {
        try {
          return window.katex.renderToString(item.tex, {
            displayMode: item.display,
            throwOnError: false,
            strict: 'ignore'
          });
        } catch (e) { /* fall through to the raw formula */ }
      }
      return esc(item.tex);
    });
    return html;
  }

  md.renderer.rules.fence = function (tokens, idx) {
    var token = tokens[idx];
    var info = (token.info || '').trim();
    var lang = langOf(info);
    var code = token.content;
    var highlighted;
    if (window.hljs && lang && window.hljs.getLanguage(lang)) {
      try {
        highlighted = window.hljs.highlight(code, { language: lang, ignoreIllegals: true }).value;
      } catch (e) { highlighted = esc(code); }
    } else {
      highlighted = esc(code);
    }
    return '<div class="codeblock"><div class="code-head"><span>' + esc(lang || 'text') +
      '</span><button class="copy" type="button">' + esc(state.cfg.copy || 'Copy') +
      '</button></div><pre><code class="hljs">' + highlighted + '</code></pre></div>';
  };

  var state = {
    cfg: {},
    current: null,
    messages: null,
    transcript: null,
    empty: null,
    usageEl: null,
    pinned: true
  };

  function post(message) {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.sidecar) {
      window.webkit.messageHandlers.sidecar.postMessage(message);
    }
  }

  function updateJump() {
    var el = state.transcript;
    var jump = document.getElementById('jump');
    if (!el || !jump) return;
    var distance = el.scrollHeight - el.scrollTop - el.clientHeight;
    jump.hidden = distance < 240;
  }

  function isPinned() {
    var el = state.transcript;
    if (!el) return true;
    return el.scrollHeight - el.scrollTop - el.clientHeight < 90;
  }

  function scrollToBottom(force) {
    if (!state.transcript) return;
    if (!force && !state.pinned) return;
    state.transcript.scrollTop = state.transcript.scrollHeight;
  }

  function updateEmpty() {
    if (!state.empty || !state.messages) return;
    var empty = state.messages.children.length === 0;
    state.empty.style.display = empty ? '' : 'none';
  }

  function addUser(text) {
    // A new prompt starts a new assistant target; deltas create its node.
    state.current = null;
    var wrap = document.createElement('div');
    wrap.className = 'msg user';
    var bubble = document.createElement('div');
    bubble.className = 'bubble';
    bubble.textContent = text;
    wrap.appendChild(bubble);
    state.messages.appendChild(wrap);
    state.pinned = true;
    updateEmpty();
    scrollToBottom(true);
  }

  function startAssistant() {
    var wrap = document.createElement('div');
    wrap.className = 'msg assistant';
    var avatar = document.createElement('div');
    avatar.className = 'avatar';
    var mark = document.createElement('img');
    mark.src = 'opencode.svg';
    mark.alt = '';
    mark.setAttribute('draggable', 'false');
    avatar.appendChild(mark);
    var body = document.createElement('div');
    body.className = 'body streaming';
    var plain = document.createElement('div');
    plain.className = 'plain';
    body.appendChild(plain);
    var thinking = document.createElement('div');
    thinking.className = 'thinking';
    thinking.setAttribute('aria-label', 'Thinking');
    thinking.innerHTML = '<span></span><span></span><span></span>';
    body.appendChild(thinking);
    wrap.appendChild(avatar);
    wrap.appendChild(body);
    state.messages.appendChild(wrap);
    state.current = {
      el: wrap, body: body, plain: plain, raw: '', rendered: false,
      thinking: thinking, tools: [], reasoning: '',
      reasoningEl: null, reasoningText: null
    };
    updateEmpty();
    return state.current;
  }

  // A half-written fence or `$$` would render as prose and then reflow into a
  // code block / formula a moment later. Idle renders wait for a stable tail;
  // the final render is always allowed.
  function stableTail(text) {
    var fences = (text.match(/^\s*(?:`{3,}|~{3,})/gm) || []).length;
    if (fences % 2) return false;
    var display = (text.match(/\$\$/g) || []).length;
    if (display % 2) return false;
    if (/\\$/.test(text)) return false;
    // Only finalize at a line boundary: freezing a prefix mid-word would put
    // the rest of that word in a separate block below it.
    if (!/\n\s*$/.test(text)) return false;
    return true;
  }

  function appendDelta(text) {
    var current = state.current || startAssistant();
    if (current.thinking) {
      current.thinking.remove();
      current.thinking = null;
    }
    current.raw += text;
    current.el.dataset.raw = current.raw;
    if (current.rendered) {
      // Keep the formatted prefix frozen; new text grows in a plain tail so
      // nothing already on screen ever flips back to raw Markdown.
      if (!current.tail) {
        current.tail = document.createElement('div');
        current.tail.className = 'plain tail';
        current.body.appendChild(current.tail);
      }
      current.tail.textContent += text;
    } else if (current.plain) {
      current.plain.textContent = current.raw;
    }
    scrollToBottom(false);
    updateJump();
  }

  function startReasoning() {
    var current = state.current || startAssistant();
    if (current.reasoningEl) return;
    var details = document.createElement('details');
    details.className = 'reasoning live';
    var summary = document.createElement('summary');
    summary.textContent = state.cfg.thinkingLive || 'Thinking…';
    var text = document.createElement('div');
    text.className = 'reasoning-text';
    details.appendChild(summary);
    details.appendChild(text);
    var anchor = current.body.querySelector('.live-tools') || current.body.firstChild;
    current.body.insertBefore(details, anchor);
    current.reasoningEl = details;
    current.reasoningText = text;
    scrollToBottom(false);
    updateJump();
  }

  function appendReasoning(delta) {
    var current = state.current || startAssistant();
    if (!current.reasoningEl) startReasoning();
    if (!current.reasoningText) return;
    current.reasoning += delta;
    current.reasoningText.textContent = current.reasoning;
    scrollToBottom(false);
    updateJump();
  }

  function endReasoning() {
    var current = state.current;
    if (!current || !current.reasoningEl) return;
    var summary = current.reasoningEl.querySelector('summary');
    if (summary) summary.textContent = state.cfg.thinking || 'Thinking';
  }

  function toolLabel(name) {
    return String(name || 'tool').replace(/^notion_notion-/, 'notion-');
  }

  function toolsMarkup(tools) {
    var html = '<div class="live-tools">';
    for (var i = 0; i < tools.length; i++) {
      var tool = tools[i];
      var failed = tool.status === 'failed';
      html += '<div class="live-tool ' + (failed ? 'failed' : 'done') + '">' +
        '<span class="dot"></span>' +
        '<span class="tool-name">' + esc(toolLabel(tool.name)) + '</span>' +
        '<span class="meta">' + esc(failed ? (state.cfg.toolFailed || 'failed')
                                           : (state.cfg.toolDone || 'done')) +
        (tool.ms ? ' · ' + (tool.ms / 1000).toFixed(1) + 's' : '') + '</span></div>';
    }
    return html + '</div>';
  }

  function appendToolCard(name, status, ms) {
    var current = state.current || startAssistant();
    if (!current.tools) current.tools = [];
    current.tools.push({ name: name, status: status, ms: ms });
    var existing = current.body.querySelector('.live-tools');
    var wrapper = document.createElement('div');
    wrapper.innerHTML = toolsMarkup(current.tools);
    var node = wrapper.firstChild;
    if (existing) existing.replaceWith(node);
    else {
      var anchor = current.reasoningEl && current.reasoningEl.nextSibling
        ? current.reasoningEl.nextSibling : current.body.firstChild;
      current.body.insertBefore(node, anchor);
    }
    scrollToBottom(false);
    updateJump();
  }

  function renderCurrent(fullText, isFinal) {
    var current = state.current || startAssistant();
    if (typeof fullText === 'string' && fullText.length) current.raw = fullText;
    if (!isFinal && !stableTail(current.raw)) {
      post({ type: 'renderSkipped', length: current.raw.length, tail: current.raw.slice(-24) });
      return;
    }
    var wasPinned = isPinned();
    if (current.thinking) {
      current.thinking.remove();
      current.thinking = null;
    }
    current.body.classList.remove('streaming');
    current.body.classList.add('md');
    current.body.innerHTML = renderMath(current.raw);
    if (current.tools && current.tools.length) {
      var wrapper = document.createElement('div');
      wrapper.innerHTML = toolsMarkup(current.tools);
      current.body.insertBefore(wrapper.firstChild, current.body.firstChild);
    }
    if (current.reasoning) {
      var details = document.createElement('details');
      details.className = 'reasoning live';
      var summary = document.createElement('summary');
      summary.textContent = state.cfg.thinking || 'Thinking';
      var text = document.createElement('div');
      text.className = 'reasoning-text';
      text.textContent = current.reasoning;
      details.appendChild(summary);
      details.appendChild(text);
      current.body.insertBefore(details, current.body.firstChild);
      current.reasoningEl = details;
      current.reasoningText = text;
    }
    current.el.dataset.raw = current.raw;
    attachCopy(current);
    current.rendered = true;
    current.plain = null;
    current.tail = null;
    post({ type: 'renderDebug', length: current.raw.length, final: !!isFinal });
    state.pinned = wasPinned;
    scrollToBottom(wasPinned);
    updateEmpty();
  }

  function attachCopy(current) {
    var actions = document.createElement('div');
    actions.className = 'msg-actions';
    var button = document.createElement('button');
    button.type = 'button';
    button.className = 'msg-copy';
    button.textContent = state.cfg.copy || 'Copy';
    actions.appendChild(button);
    current.body.appendChild(actions);
  }

  function setStreaming(on) {
    if (state.current) {
      state.current.body.classList.toggle('streaming', !!on && !state.current.rendered);
    }
  }

  function addNotice(text, isError, retry) {
    var div = document.createElement('div');
    div.className = 'notice' + (isError ? ' error' : '');
    var label = document.createElement('span');
    label.textContent = text;
    div.appendChild(label);
    if (retry) {
      var button = document.createElement('button');
      button.type = 'button';
      button.className = 'retry';
      button.textContent = state.cfg.retry || 'Retry';
      button.addEventListener('click', function () {
        button.disabled = true;
        button.textContent = state.cfg.retrying || 'Retrying…';
        post({ type: 'retry' });
      });
      div.appendChild(button);
    }
    state.messages.appendChild(div);
    updateEmpty();
    scrollToBottom(true);
  }

  function clearAll() {
    state.current = null;
    state.messages.innerHTML = '';
    state.usageEl.textContent = '';
    state.usageEl.hidden = true;
    updateEmpty();
  }

  function replay(items) {
    clearAll();
    for (var i = 0; i < items.length; i++) {
      var item = items[i] || {};
      if (item.role === 'user') {
        addUser(item.text || '');
      } else if (item.role === 'assistant' && ((item.text || '').length ||
                 (item.reasoning || '').length || (item.tools || []).length)) {
        var current = startAssistant();
        if (current.thinking) {
          current.thinking.remove();
          current.thinking = null;
        }
        current.raw = item.text;
        current.body.classList.remove('streaming');
        current.body.classList.add('md');
        var html = '';
        var tools = item.tools || [];
        if (tools.length) {
          html += '<details class="tools"><summary>' + esc(state.cfg.tools || 'Tools') +
            ' · ' + tools.length + '</summary><div class="tool-list">';
          for (var t = 0; t < tools.length; t++) {
            var tool = tools[t] || {};
            html += '<div class="tool-row">' +
              '<span class="tool-name">' + esc(tool.name || 'tool') + '</span>' +
              '<span class="tool-summary">' + esc(tool.summary || '') + '</span>' +
              '<span class="tool-status ' + esc(tool.status || '') + '">' +
              esc(tool.status || '') + '</span></div>';
          }
          html += '</div></details>';
        }
        if (item.reasoning) {
          html = '<details class="reasoning"><summary>' + esc(state.cfg.thinking || 'Thinking') +
            '</summary><div class="reasoning-text"></div></details>' + html;
        }
        html += renderMath(current.raw);
        current.body.innerHTML = html;
        if (item.reasoning) {
          current.body.querySelector('.reasoning-text').textContent = item.reasoning;
        }
        current.el.dataset.raw = current.raw;
        attachCopy(current);
        current.rendered = true;
        current.plain = null;
        current.tail = null;
      }
    }
    state.pinned = true;
    scrollToBottom(true);
    updateEmpty();
    updateJump();
  }

  function discardAssistant() {
    var current = state.current;
    if (!current) return;
    if (current.el && current.el.parentNode) current.el.parentNode.removeChild(current.el);
    state.current = null;
    updateEmpty();
  }

  function setUsage(text) {
    state.usageEl.textContent = text || '';
    state.usageEl.hidden = !text;
  }

  function setEmptyState(titleText, subtitleText, showLogo) {
    var empty = document.getElementById('empty');
    var logo = document.getElementById('empty-logo');
    var title = document.getElementById('empty-title');
    var subtitle = document.getElementById('empty-subtitle');
    if (title && titleText) title.textContent = titleText;
    if (subtitle && subtitleText) subtitle.textContent = subtitleText;
    if (typeof showLogo === 'boolean') {
      if (logo) logo.hidden = !showLogo;
      if (empty) empty.classList.toggle('canvas', showLogo);
    }
  }

  function configure(cfg) {
    state.cfg = cfg || {};
    setEmptyState(cfg && cfg.emptyTitle, cfg && cfg.emptySubtitle);
    var jump = document.getElementById('jump');
    if (jump && cfg.jump) jump.textContent = cfg.jump;
    if (cfg.appearance) document.documentElement.dataset.appearance = cfg.appearance;
  }

  function setColumnWidth(width) {
    var root = document.documentElement;
    if (typeof width === 'number' && width > 0) {
      root.style.setProperty('--column-width', Math.round(width) + 'px');
      root.classList.add('canvas-mode');
    } else {
      root.style.removeProperty('--column-width');
      root.classList.remove('canvas-mode');
    }
  }

  function handle(op) {
    if (!op || !op.op) return;
    switch (op.op) {
      case 'configure': configure(op.config); break;
      case 'emptyState': setEmptyState(op.title, op.subtitle, op.showLogo); break;
      case 'clear': clearAll(); updateJump(); break;
      case 'user': addUser(op.text || ''); break;
      case 'assistantStart': startAssistant(); break;
      case 'discardAssistant': discardAssistant(); break;
      case 'replay': replay(op.items || []); break;
      case 'delta': appendDelta(op.text || ''); break;
      case 'tool': appendToolCard(op.name || '', op.status || 'done', op.ms || 0); break;
      case 'reasoningStart': startReasoning(); break;
      case 'reasoningDelta': appendReasoning(op.text || ''); break;
      case 'reasoningEnd': endReasoning(); break;
      case 'render': renderCurrent(op.text, !!op.final); break;
      case 'notice': addNotice(op.text || '', !!op.error, !!op.retry); break;
      case 'usage': setUsage(op.text); break;
      case 'streaming': setStreaming(!!op.on); break;
      case 'columnWidth': setColumnWidth(op.width); break;
      case 'appearance': document.documentElement.dataset.appearance = op.value || 'auto'; break;
      default: break;
    }
  }

  window.sidecar = { handle: handle, configure: configure };

  document.addEventListener('DOMContentLoaded', function () {
    state.transcript = document.getElementById('transcript');
    state.messages = document.getElementById('messages');
    state.empty = document.getElementById('empty');
    state.usageEl = document.getElementById('usage');
    state.transcript.addEventListener('scroll', function () {
      state.pinned = isPinned();
      updateJump();
    }, { passive: true });

    var jump = document.getElementById('jump');
    if (jump) {
      jump.addEventListener('click', function () {
        state.pinned = true;
        scrollToBottom(true);
        updateJump();
      });
    }

    state.messages.addEventListener('error', function (event) {
      var img = event.target;
      if (!img || img.tagName !== 'IMG') return;
      var fallback = document.createElement('span');
      fallback.className = 'image-fallback';
      fallback.textContent = state.cfg.image || '[image]';
      fallback.title = img.getAttribute('src') || '';
      img.replaceWith(fallback);
    }, true);

    state.messages.addEventListener('click', function (event) {
      var messageCopy = event.target.closest && event.target.closest('.msg-copy');
      if (messageCopy) {
        var message = messageCopy.closest('.msg.assistant');
        post({ type: 'copy', text: message ? (message.dataset.raw || '') : '' });
        var copied = state.cfg.copied || 'Copied';
        messageCopy.textContent = copied;
        setTimeout(function () { messageCopy.textContent = state.cfg.copy || 'Copy'; }, 1200);
        return;
      }
      var copy = event.target.closest && event.target.closest('.copy');
      if (copy) {
        var block = copy.closest('.codeblock');
        var code = block && block.querySelector('code');
        if (code) {
          post({ type: 'copy', text: code.innerText });
          var label = state.cfg.copied || 'Copied';
          copy.textContent = label;
          setTimeout(function () { copy.textContent = state.cfg.copy || 'Copy'; }, 1200);
        }
        return;
      }
      var link = event.target.closest && event.target.closest('a[href]');
      if (link) {
        event.preventDefault();
        post({ type: 'openURL', url: link.href });
      }
    });

    post({ type: 'ready' });
  });
})();
