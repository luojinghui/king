import WebKit

/// Direction memory for WebKit's native find, which can't count matches.
@MainActor
final class NativeFindState {
    var query = ""
    var index = 0
}

extension WKWebView {
    /// WebKit page find: selects the next (or previous) match. The total is unknown, so a hit
    /// reports `FindCount.unknown`.
    func nativeFind(_ q: String, index: Int, state: NativeFindState) async -> (count: Int, index: Int) {
        let backwards = q == state.query && index < state.index
        state.query = q
        state.index = index
        let config = WKFindConfiguration()
        config.caseSensitive = false
        config.wraps = true
        config.backwards = backwards
        let found: Bool = await withCheckedContinuation { continuation in
            find(q, configuration: config) { result in continuation.resume(returning: result.matchFound) }
        }
        return (found ? FindCount.unknown : 0, index)
    }

    func clearNativeFind(state: NativeFindState) {
        state.query = ""
        state.index = 0
        evaluateJavaScript("window.getSelection && window.getSelection().removeAllRanges()")
    }
}

/// Rendered Markdown: every match highlighted, the current one stronger and scrolled to a third
/// of the viewport (spec 05 §1.2). Installs itself on first use; a reload starts clean.
enum MarkdownFindScript {
    static let call = #"""
    if (!window.__foFind) {
      var style = document.createElement('style');
      style.textContent = 'mark.fo-fh{background:#ffe58a;color:#1f1d1a;border-radius:2px;padding:0}' +
        '@media (prefers-color-scheme: dark){mark.fo-fh{background:#6a4b12;color:#ffe7b0}}' +
        'mark.fo-fh.fo-cur{background:#ff9f1a;color:#1f1d1a}' +
        '@media (prefers-color-scheme: dark){mark.fo-fh.fo-cur{background:#ffb13d}}';
      document.head.appendChild(style);
      var marks = [], lastQ = null;
      var root = function(){ return document.querySelector('article.markdown-body') || document.body; };
      window.__foFindClear = function(){
        marks.forEach(function(m){ m.replaceWith(document.createTextNode(m.textContent)); });
        marks = []; lastQ = null; root().normalize();
      };
      window.__foFind = function(q, i){
        if (q !== lastQ) {
          window.__foFindClear(); lastQ = q;
          var ql = q.toLowerCase(), w = document.createTreeWalker(root(), NodeFilter.SHOW_TEXT, null), ts = [];
          while (w.nextNode()) {
            var p = w.currentNode.parentNode;
            if (p && !/^(SCRIPT|STYLE)$/.test(p.nodeName)) ts.push(w.currentNode);
          }
          ts.forEach(function(t){
            var s = t.nodeValue, low = s.toLowerCase(), k = low.indexOf(ql);
            if (k < 0) return;
            var fr = document.createDocumentFragment(), last = 0;
            while (k >= 0) {
              fr.append(s.slice(last, k));
              var m = document.createElement('mark'); m.className = 'fo-fh'; m.textContent = s.slice(k, k + q.length);
              fr.append(m); marks.push(m); last = k + q.length; k = low.indexOf(ql, last);
            }
            fr.append(s.slice(last)); t.replaceWith(fr);
          });
        }
        var n = marks.length;
        if (!n) return {count: 0, index: 0};
        i = ((i % n) + n) % n;
        marks.forEach(function(m, j){ m.classList.toggle('fo-cur', j === i); });
        var r = marks[i].getBoundingClientRect();
        window.scrollTo({top: window.scrollY + r.top - window.innerHeight / 3, behavior: 'smooth'});
        return {count: n, index: i};
      };
    }
    return window.__foFind(q, i);
    """#
}

extension PreviewWebView: FindTarget {
    func find(_ q: String, index: Int) async -> (count: Int, index: Int) {
        guard isMarkdownPage else { return await nativeFind(q, index: index, state: nativeFindState) }
        let result = try? await callAsyncJavaScript(MarkdownFindScript.call, arguments: ["q": q, "i": index],
                                                    in: nil, contentWorld: .page)
        guard let dict = result as? [String: Any] else { return (0, 0) }
        let count = (dict["count"] as? NSNumber)?.intValue ?? 0
        let shown = (dict["index"] as? NSNumber)?.intValue ?? 0
        return (count, shown)
    }

    func clearFind() {
        if isMarkdownPage {
            evaluateJavaScript("window.__foFindClear && window.__foFindClear()")
        } else {
            clearNativeFind(state: nativeFindState)
        }
    }
}
