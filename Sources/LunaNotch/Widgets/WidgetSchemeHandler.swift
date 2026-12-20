import Foundation
import UniformTypeIdentifiers
import WebKit

/// Custom `lunanotch-widget://` URL scheme handler that serves LunaNotch's widget host runtime
/// and local widget files directly inside WebKit — zero localhost TCP ports, zero Node.js server.
/// Supports:
/// - Per-display widget placement (`isMainScreen`)
/// - Global `main.css` auto-injection
/// - Multi-file sibling `.js`/`.jsx`/`.json` imports inside `*.widget/` folders
/// - Native `geolocation.getCurrentPosition` bridge & zero-port CORS-free `fetchProxy` bridge
final class WidgetSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "lunanotch-widget"

    private let widgetsDirectoryProvider: () -> URL
    private let activeWidgetsProvider: () -> [DesktopWidgetItem]
    private let placementProvider: (String) -> WidgetScreenPlacement
    private let isMainScreen: Bool

    init(
        isMainScreen: Bool,
        widgetsDirectoryProvider: @escaping () -> URL,
        activeWidgetsProvider: @escaping () -> [DesktopWidgetItem],
        placementProvider: @escaping (String) -> WidgetScreenPlacement
    ) {
        self.isMainScreen = isMainScreen
        self.widgetsDirectoryProvider = widgetsDirectoryProvider
        self.activeWidgetsProvider = activeWidgetsProvider
        self.placementProvider = placementProvider
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            respondError(urlSchemeTask, status: 400, message: "Invalid URL")
            return
        }

        let host = url.host ?? ""
        let path = url.path

        if host == "host" {
            if path == "/index.html" || path == "/" || path.isEmpty {
                let html = buildHostHTML()
                respond(urlSchemeTask, data: Data(html.utf8), mimeType: "text/html", textEncoding: "utf-8")
                return
            }
            if path.hasPrefix("/files/") {
                let rel = String(path.dropFirst("/files/".count))
                serveLocalFile(relativePath: rel, task: urlSchemeTask)
                return
            }
            respondError(urlSchemeTask, status: 404, message: "Not Found")
            return
        }

        if host == "files" {
            let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
            serveLocalFile(relativePath: trimmed, task: urlSchemeTask)
            return
        }

        respondError(urlSchemeTask, status: 404, message: "Unknown host")
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // Synchronous in-memory responses complete immediately.
    }

    private func serveLocalFile(relativePath: String, task urlSchemeTask: WKURLSchemeTask) {
        let root = widgetsDirectoryProvider().standardizedFileURL
        let decoded = relativePath.removingPercentEncoding ?? relativePath
        let fileURL = root.appendingPathComponent(decoded).standardizedFileURL

        // Strict path-traversal defense: file MUST reside inside the widgets directory
        guard fileURL.path.hasPrefix(root.path + "/") || fileURL.path == root.path else {
            respondError(urlSchemeTask, status: 403, message: "Forbidden")
            return
        }

        guard let data = try? Data(contentsOf: fileURL) else {
            respondError(urlSchemeTask, status: 404, message: "File not found")
            return
        }

        let mime = mimeType(for: fileURL)
        let encoding = mime.hasPrefix("text/") || mime.contains("javascript") || mime.contains("json") || mime.contains("svg") ? "utf-8" : nil
        respond(urlSchemeTask, data: data, mimeType: mime, textEncoding: encoding)
    }

    /// Collects sibling `.js`, `.jsx`, and `.json` files inside a `.widget/` folder for multi-file relative imports.
    private func collectSiblingModules(for widgetEntryURL: URL) -> [String: String] {
        let folder = widgetEntryURL.deletingLastPathComponent()
        guard folder.pathExtension.lowercased() == "widget" else { return [:] }
        var modules: [String: String] = [:]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [:] }

        let basePath = folder.standardizedFileURL.path + "/"
        var count = 0
        for case let fileURL as URL in enumerator {
            if count >= 40 { break } // Guard against huge node_modules trees
            let std = fileURL.standardizedFileURL
            if std.path.contains("/node_modules/") { continue }
            let ext = std.pathExtension.lowercased()
            guard ext == "js" || ext == "jsx" || ext == "json" else { continue }
            guard let data = try? Data(contentsOf: std), data.count <= 262_144,
                  let text = String(data: data, encoding: .utf8) else { continue }
            let rel = std.path.replacingOccurrences(of: basePath, with: "")
            modules[rel] = text
            count += 1
        }
        return modules
    }

    /// Inlines active widget manifest, sibling modules, and global `main.css` directly into the host page.
    private func buildHostHTML() -> String {
        let root = widgetsDirectoryProvider()
        let userMainCSS: String = {
            let cssURL = root.appendingPathComponent("main.css")
            guard let data = try? Data(contentsOf: cssURL),
                  let text = String(data: data, encoding: .utf8) else { return "" }
            return text.replacingOccurrences(of: "</style>", with: "<\\/style>")
        }()

        let widgets = activeWidgetsProvider().filter { w in
            guard w.isEnabled && w.kind != .nativeClock else { return false }
            let placement = placementProvider(w.id)
            if placement == .mainOnly && !isMainScreen {
                return false
            }
            return true
        }

        var payload: [[String: Any]] = []
        for w in widgets {
            var source = ""
            var modules: [String: String] = [:]
            if w.kind != .html, let fileURL = w.entryFileURL,
               let data = try? Data(contentsOf: fileURL),
               let text = String(data: data, encoding: .utf8) {
                source = text
                modules = collectSiblingModules(for: fileURL)
            }
            payload.append([
                "id": w.id,
                "name": w.name,
                "kind": w.kind.rawValue,
                "entry": w.relativeEntryPath,
                "shellApproved": w.isShellApproved,
                "source": source,
                "modules": modules
            ])
        }

        let jsonData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("[]".utf8)
        let jsonStr = (String(data: jsonData, encoding: .utf8) ?? "[]")
            .replacingOccurrences(of: "</script>", with: "<\\/script>")

        return Self.hostHTMLTemplate
            .replacingOccurrences(of: "__LUNANOTCH_USER_MAIN_CSS__", with: userMainCSS)
            .replacingOccurrences(of: "__LUNANOTCH_WIDGET_BUNDLE_JSON__", with: jsonStr)
    }

    private func respond(_ task: WKURLSchemeTask, data: Data, mimeType: String, textEncoding: String? = nil) {
        guard let url = task.request.url else { return }
        let response = URLResponse(
            url: url,
            mimeType: mimeType,
            expectedContentLength: data.count,
            textEncodingName: textEncoding
        )
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private func respondError(_ task: WKURLSchemeTask, status: Int, message: String) {
        guard let url = task.request.url else { return }
        let data = Data(message.utf8)
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": "text/plain; charset=utf-8",
                "Content-Length": "\(data.count)"
            ]
        )!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "js", "mjs", "jsx": return "application/javascript"
        case "css": return "text/css"
        case "html", "htm": return "text/html"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        default:
            if let utType = UTType(filenameExtension: url.pathExtension),
               let preferred = utType.preferredMIMEType {
                return preferred
            }
            return "application/octet-stream"
        }
    }

    // MARK: - Lightweight Native-Bridge Widget Host Runtime (Zero Node.js, Built-in JSX + Module Loader)

    static let hostHTMLTemplate: String = #"""
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <style>
        html, body, #lunanotch-root {
          margin: 0;
          padding: 0;
          width: 100vw;
          height: 100vh;
          background: transparent !important;
          overflow: hidden;
          user-select: none;
          -webkit-user-select: none;
          pointer-events: none;
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", sans-serif;
        }
        .lunanotch-widget-host {
          position: absolute;
          pointer-events: auto;
        }
        .lunanotch-widget-iframe {
          border: none;
          background: transparent;
          width: 100%;
          height: 100%;
          pointer-events: auto;
        }
      </style>
      <style id="lunanotch-user-main-css">__LUNANOTCH_USER_MAIN_CSS__</style>
    </head>
    <body>
      <div id="lunanotch-root"></div>
      <script id="lunanotch-manifest" type="application/json">__LUNANOTCH_WIDGET_BUNDLE_JSON__</script>
      <script>
      (function () {
        'use strict';

        // 1. Secure Native Bridges (Shell, CORS-Free Fetch, CoreLocation — zero localhost ports)
        const pendingCalls = new Map();
        let nextCallId = 1;

        window.__lunaNotchShellResolve = function (callId, output, error) {
          const entry = pendingCalls.get(callId);
          if (!entry) return;
          pendingCalls.delete(callId);
          if (error) entry.reject(new Error(error));
          else entry.resolve(output || '');
        };

        window.__lunaNotchFetchResolve = function (callId, status, body, error) {
          const entry = pendingCalls.get(callId);
          if (!entry) return;
          pendingCalls.delete(callId);
          if (error) entry.reject(new Error(error));
          else entry.resolve({
            ok: status >= 200 && status < 300,
            status,
            text: () => Promise.resolve(body || ''),
            json: () => Promise.resolve(JSON.parse(body || 'null'))
          });
        };

        window.__lunaNotchLocationResolve = function (callId, payload, error) {
          const entry = pendingCalls.get(callId);
          if (!entry) return;
          pendingCalls.delete(callId);
          if (error) entry.reject(new Error(error));
          else entry.resolve(payload);
        };

        function createRunForWidget(widgetId) {
          return function run(command) {
            return new Promise((resolve, reject) => {
              const callId = String(nextCallId++);
              pendingCalls.set(callId, { resolve, reject });
              try {
                window.webkit.messageHandlers.lunaNotchShell.postMessage({
                  callId,
                  widgetId,
                  command: String(command || '')
                });
              } catch (e) {
                pendingCalls.delete(callId);
                reject(e);
              }
            });
          };
        }

        function fetchProxy(url, options) {
          const opts = options || {};
          return new Promise((resolve, reject) => {
            const callId = String(nextCallId++);
            pendingCalls.set(callId, { resolve, reject });
            try {
              window.webkit.messageHandlers.lunaNotchFetch.postMessage({
                callId,
                url: String(url || ''),
                method: String(opts.method || 'GET'),
                headers: opts.headers || {},
                body: opts.body ? String(opts.body) : ''
              });
            } catch (e) {
              pendingCalls.delete(callId);
              reject(e);
            }
          });
        }

        // Übersicht-compatible `geolocation.getCurrentPosition(callback)`
        window.geolocation = {
          getCurrentPosition(callback) {
            const p = new Promise((resolve, reject) => {
              const callId = String(nextCallId++);
              pendingCalls.set(callId, { resolve, reject });
              try {
                window.webkit.messageHandlers.lunaNotchLocation.postMessage({ callId });
              } catch (e) {
                pendingCalls.delete(callId);
                reject(e);
              }
            });
            if (typeof callback === 'function') {
              p.then(data => callback(data)).catch(() => callback(null));
            }
            return p;
          }
        };

        // 2. React-compatible VDOM + Emotion-compatible css/styled
        const styleTag = document.createElement('style');
        document.head.appendChild(styleTag);
        let styleCounter = 0;

        const UNITLESS_CSS = new Set([
          'opacity', 'fontWeight', 'lineHeight', 'zIndex', 'zoom',
          'flex', 'flexGrow', 'flexShrink', 'order', 'orphans', 'widows',
          'columnCount', 'fillOpacity', 'strokeOpacity', 'strokeWidth', 'scale'
        ]);

        function css(strings, ...values) {
          let raw = '';
          if (typeof strings === 'string') {
            raw = strings;
          } else if (Array.isArray(strings)) {
            strings.forEach((s, i) => { raw += s + (i < values.length ? values[i] : ''); });
          } else if (strings && typeof strings === 'object') {
            raw = Object.entries(strings).map(([k, v]) => {
              const val = (typeof v === 'number' && !UNITLESS_CSS.has(k)) ? (v + 'px') : v;
              return k.replace(/[A-Z]/g, m => '-' + m.toLowerCase()) + ':' + val + ';';
            }).join('');
          }
          const cls = 'lunanotch-css-' + (++styleCounter);
          styleTag.appendChild(document.createTextNode('.' + cls + ' { ' + raw + ' }\n'));
          return cls;
        }

        const Fragment = Symbol('LunaNotch.Fragment');
        function createElement(type, props, ...children) {
          return { type, props: props || {}, children: children.flat(Infinity) };
        }
        const ReactShim = { createElement, Fragment };

        const styled = new Proxy(function (tag) {
          return function (strings, ...values) {
            const cls = css(strings, ...values);
            return function (props) {
              const merged = Object.assign({}, props, {
                className: [cls, props && props.className].filter(Boolean).join(' ')
              });
              return createElement(tag, merged, props && props.children);
            };
          };
        }, {
          get(target, prop) {
            return target(String(prop));
          }
        });

        function applyStyleObject(el, styleObj) {
          for (const [k, v] of Object.entries(styleObj)) {
            if (v === undefined || v === null) continue;
            if (typeof v === 'number' && !UNITLESS_CSS.has(k)) {
              el.style[k] = v + 'px';
            } else {
              el.style[k] = String(v);
            }
          }
        }

        function renderVNode(vnode) {
          if (vnode === null || vnode === undefined || typeof vnode === 'boolean') {
            return document.createTextNode('');
          }
          if (typeof vnode === 'string' || typeof vnode === 'number') {
            return document.createTextNode(String(vnode));
          }
          if (Array.isArray(vnode)) {
            const frag = document.createDocumentFragment();
            vnode.forEach(c => frag.appendChild(renderVNode(c)));
            return frag;
          }
          if (vnode instanceof Node) return vnode;
          if (vnode.type === Fragment) {
            const frag = document.createDocumentFragment();
            (vnode.children || []).forEach(c => frag.appendChild(renderVNode(c)));
            return frag;
          }
          if (typeof vnode.type === 'function') {
            const props = Object.assign({}, vnode.props, { children: vnode.children });
            return renderVNode(vnode.type(props));
          }
          const el = document.createElement(vnode.type);
          const props = vnode.props || {};
          for (const [k, v] of Object.entries(props)) {
            if (k === 'children' || v === undefined || v === null) continue;
            if (k === 'className') el.className = v;
            else if (k === 'style' && typeof v === 'object') applyStyleObject(el, v);
            else if (k === 'dangerouslySetInnerHTML' && v.__html !== undefined) el.innerHTML = v.__html;
            else if (k.startsWith('on') && typeof v === 'function') {
              el.addEventListener(k.slice(2).toLowerCase(), v);
            } else {
              el.setAttribute(k, String(v));
            }
          }
          if (vnode.type === 'style') {
            el.textContent = (vnode.children || []).map(c => (c == null ? '' : String(c))).join('');
          } else {
            (vnode.children || []).forEach(c => el.appendChild(renderVNode(c)));
          }
          return el;
        }

        // 3. Built-in Recursive-Descent JSX Transpiler + Multi-File ESM Resolver
        function transpileJSX(src) {
          let i = 0;
          const n = src.length;

          function isIdentStart(ch) { return /[A-Za-z_$]/.test(ch); }
          function isIdentChar(ch) { return /[\w$.:-]/.test(ch); }

          function skipString(quote) {
            let out = src[i++];
            while (i < n) {
              const ch = src[i];
              if (ch === '\\') { out += ch + (src[i + 1] || ''); i += 2; continue; }
              if (quote === '`' && ch === '$' && src[i + 1] === '{') {
                out += '${'; i += 2;
                out += parseBalanced('{', '}');
                out += '}';
                continue;
              }
              out += ch; i++;
              if (ch === quote) break;
            }
            return out;
          }

          function skipComment() {
            if (src[i] === '/' && src[i + 1] === '/') {
              let out = '';
              while (i < n && src[i] !== '\n') out += src[i++];
              return out;
            }
            if (src[i] === '/' && src[i + 1] === '*') {
              let out = '/*'; i += 2;
              while (i < n && !(src[i] === '*' && src[i + 1] === '/')) out += src[i++];
              if (i < n) { out += '*/'; i += 2; }
              return out;
            }
            return null;
          }

          function looksLikeJSXStart(prevNonSpace) {
            if (src[i] !== '<') return false;
            const next = src[i + 1];
            if (!next || !(next === '>' || isIdentStart(next))) return false;
            if (prevNonSpace && /[A-Za-z0-9_$\)\]]/.test(prevNonSpace)) return false;
            return true;
          }

          function parseBalanced(openCh, closeCh) {
            let depth = 1;
            let out = '';
            let prev = openCh;
            while (i < n && depth > 0) {
              const cmt = skipComment();
              if (cmt !== null) { out += cmt; continue; }
              const ch = src[i];
              if (ch === '"' || ch === "'" || ch === '`') {
                out += skipString(ch);
                prev = ch;
                continue;
              }
              if (ch === openCh) { depth++; out += ch; prev = ch; i++; continue; }
              if (ch === closeCh) {
                depth--;
                if (depth === 0) { i++; break; }
                out += ch; prev = ch; i++; continue;
              }
              if (looksLikeJSXStart(prev)) {
                out += parseJSXElement();
                prev = ')';
                continue;
              }
              out += ch;
              if (!/\s/.test(ch)) prev = ch;
              i++;
            }
            return out;
          }

          function parseJSXElement() {
            i++; // consume '<'
            let isFragment = false;
            let tag = '';
            if (src[i] === '>') {
              isFragment = true;
              i++;
            } else {
              while (i < n && isIdentChar(src[i])) tag += src[i++];
            }

            let propsParts = [];
            let selfClosing = false;

            if (!isFragment) {
              while (i < n) {
                while (i < n && /\s/.test(src[i])) i++;
                if (src[i] === '/' && src[i + 1] === '>') {
                  selfClosing = true; i += 2; break;
                }
                if (src[i] === '>') { i++; break; }
                if (src[i] === '{' && src.slice(i + 1, i + 4) === '...') {
                  i += 4;
                  const spreadExpr = parseBalanced('{', '}');
                  propsParts.push('...' + spreadExpr);
                  continue;
                }
                let attrName = '';
                while (i < n && isIdentChar(src[i])) attrName += src[i++];
                while (i < n && /\s/.test(src[i])) i++;
                if (src[i] === '=') {
                  i++;
                  while (i < n && /\s/.test(src[i])) i++;
                  if (src[i] === '"' || src[i] === "'") {
                    const val = skipString(src[i]);
                    propsParts.push(JSON.stringify(attrName) + ':' + val);
                  } else if (src[i] === '{') {
                    i++;
                    const expr = parseBalanced('{', '}');
                    propsParts.push(JSON.stringify(attrName) + ':(' + expr + ')');
                  }
                } else if (attrName) {
                  propsParts.push(JSON.stringify(attrName) + ':true');
                } else {
                  i++;
                }
              }
            }

            const children = [];
            if (!selfClosing) {
              while (i < n) {
                if (src[i] === '<' && src[i + 1] === '/') {
                  i += 2;
                  while (i < n && src[i] !== '>') i++;
                  if (i < n) i++;
                  break;
                }
                if (src[i] === '<' && (src[i + 1] === '>' || isIdentStart(src[i + 1] || ''))) {
                  children.push(parseJSXElement());
                  continue;
                }
                if (src[i] === '{') {
                  i++;
                  const expr = parseBalanced('{', '}').trim();
                  if (expr.length > 0) children.push('(' + expr + ')');
                  continue;
                }
                let text = '';
                while (i < n && src[i] !== '<' && src[i] !== '{') text += src[i++];
                const cleaned = text.replace(/\s*\n\s*/g, ' ');
                if (cleaned.trim().length > 0) {
                  children.push(JSON.stringify(cleaned));
                }
              }
            }

            const tagExpr = isFragment
              ? 'React.Fragment'
              : (/^[A-Z]/.test(tag) ? tag : JSON.stringify(tag));
            const propsExpr = propsParts.length > 0 ? ('{' + propsParts.join(',') + '}') : 'null';
            const args = [tagExpr, propsExpr].concat(children);
            return 'React.createElement(' + args.join(',') + ')';
          }

          let out = '';
          let prev = '';
          while (i < n) {
            const cmt = skipComment();
            if (cmt !== null) { out += cmt; continue; }
            const ch = src[i];
            if (ch === '"' || ch === "'" || ch === '`') {
              out += skipString(ch);
              prev = ch;
              continue;
            }
            if (looksLikeJSXStart(prev)) {
              out += parseJSXElement();
              prev = ')';
              continue;
            }
            out += ch;
            if (!/\s/.test(ch)) prev = ch;
            i++;
          }
          return out;
        }

        function transformModuleSource(source) {
          let code = transpileJSX(source);
          // Rewrite ES imports -> __require(...)
          code = code.replace(/import\s+\{([^}]+)\}\s+from\s+['"]([^'"]+)['"];?/g, 'const {$1} = __require("$2");');
          code = code.replace(/import\s+\*\s+as\s+([A-Za-z_$][\w$]*)\s+from\s+['"]([^'"]+)['"];?/g, 'const $1 = __require("$2");');
          code = code.replace(/import\s+([A-Za-z_$][\w$]*)\s+from\s+['"]([^'"]+)['"];?/g, 'const __imp_$1 = __require("$2"); const $1 = (__imp_$1 && __imp_$1.default !== undefined) ? __imp_$1.default : __imp_$1;');
          code = code.replace(/export\s+default\s+/g, '__exports.default = ');
          const exportedNames = [];
          code = code.replace(/export\s+(?:const|let|var)\s+([A-Za-z_$][\w$]*)/g, (_, n) => {
            exportedNames.push(n);
            return 'const ' + n;
          });
          code = code.replace(/export\s+function\s+([A-Za-z_$][\w$]*)/g, (_, n) => {
            exportedNames.push(n);
            return 'function ' + n;
          });
          if (exportedNames.length > 0) {
            code += '\n' + exportedNames.map(n => '__exports.' + n + ' = ' + n + ';').join('\n');
          }
          return code;
        }

        function createModuleLoader(item, __uebersicht) {
          const rawModules = item.modules || {};
          const cache = new Map();

          function resolveKey(fromFile, reqPath) {
            const parts = fromFile.split('/').slice(0, -1).concat(reqPath.split('/'));
            const stack = [];
            for (const p of parts) {
              if (!p || p === '.') continue;
              if (p === '..') stack.pop();
              else stack.push(p);
            }
            const base = stack.join('/');
            const candidates = [base, base + '.js', base + '.jsx', base + '.json', base + '/index.js', base + '/index.jsx'];
            for (const c of candidates) {
              if (Object.prototype.hasOwnProperty.call(rawModules, c)) return c;
            }
            return null;
          }

          function loadModule(currentFile, specifier) {
            if (specifier === 'uebersicht') return __uebersicht;
            if (specifier === 'react') return ReactShim;
            const key = resolveKey(currentFile, specifier);
            if (!key) throw new Error('Cannot resolve module "' + specifier + '"');
            if (cache.has(key)) return cache.get(key);
            if (key.endsWith('.json')) {
              const parsed = JSON.parse(rawModules[key]);
              cache.set(key, parsed);
              return parsed;
            }
            const modExports = {};
            const modObj = { exports: modExports };
            cache.set(key, modExports);
            const transformed = transformModuleSource(rawModules[key]);
            const localReq = (s) => loadModule(key, s);
            const fn = new Function('React', '__uebersicht', '__exports', 'exports', 'module', '__require', 'require', transformed);
            fn(ReactShim, __uebersicht, modExports, modExports, modObj, localReq, localReq);
            const finalExp = (modObj.exports !== modExports) ? modObj.exports : modExports;
            cache.set(key, finalExp);
            return finalExp;
          }

          return {
            executeEntry() {
              const __exports = {};
              const modObj = { exports: __exports };
              const entryFile = item.entry.split('/').pop() || 'index.jsx';
              const localReq = (s) => loadModule(entryFile, s);
              const transformed = transformModuleSource(item.source || '');
              const fn = new Function('React', '__uebersicht', '__exports', 'exports', 'module', '__require', 'require', transformed);
              fn(ReactShim, __uebersicht, __exports, __exports, modObj, localReq, localReq);
              return (modObj.exports !== __exports) ? modObj.exports : __exports;
            }
          };
        }

        // 4. Power-Aware Coalesced Widget Scheduler + External Refresh Hook
        let powerPaused = false;
        let powerMultiplier = 1.0;
        const activeRuntimes = [];

        window.__lunaNotchPower = {
          setPaused(paused) {
            const wasPaused = powerPaused;
            powerPaused = Boolean(paused);
            if (powerPaused) {
              activeRuntimes.forEach(rt => rt.pause());
            } else if (wasPaused) {
              activeRuntimes.forEach(rt => rt.resume());
            }
          },
          setMultiplier(mult) {
            const next = Math.max(1.0, Number(mult) || 1.0);
            if (next !== powerMultiplier) {
              powerMultiplier = next;
              if (!powerPaused) {
                activeRuntimes.forEach(rt => rt.reschedule());
              }
            }
          }
        };

        window.__lunaNotchRefreshWidget = function (widgetId) {
          activeRuntimes.forEach(rt => {
            if (!widgetId || rt.id === widgetId) rt.forceRefresh();
          });
        };

        // 5. Hover / Mouse Passthrough Detection
        let hoveringWidget = false;
        document.addEventListener('mousemove', (e) => {
          const el = document.elementFromPoint(e.clientX, e.clientY);
          const isOver = Boolean(el && el.closest && el.closest('.lunanotch-widget-host'));
          if (isOver !== hoveringWidget) {
            hoveringWidget = isOver;
            try {
              window.webkit.messageHandlers.lunaNotchInteraction.postMessage(isOver ? 'enter' : 'leave');
            } catch (_) {}
          }
        }, { passive: true });

        // 6. Widget Loader
        function loadWidgets() {
          const root = document.getElementById('lunanotch-root');
          activeRuntimes.forEach(rt => rt.destroy());
          activeRuntimes.length = 0;
          root.innerHTML = '';

          let manifest = [];
          try {
            manifest = JSON.parse(document.getElementById('lunanotch-manifest').textContent || '[]');
          } catch (_) {
            manifest = [];
          }

          for (const item of manifest) {
            const hostEl = document.createElement('div');
            hostEl.className = 'lunanotch-widget-host';
            hostEl.dataset.widgetId = item.id;
            root.appendChild(hostEl);

            if (item.kind === 'html') {
              const frame = document.createElement('iframe');
              frame.className = 'lunanotch-widget-iframe';
              frame.src = '/files/' + encodeURI(item.entry);
              hostEl.style.inset = '0';
              hostEl.appendChild(frame);
              continue;
            }

            try {
              const runFn = createRunForWidget(item.id);
              const __uebersicht = { run: runFn, fetch: fetchProxy, request: fetchProxy, css, styled, React: ReactShim };
              const loader = createModuleLoader(item, __uebersicht);
              const mod = loader.executeEntry();
              mountUebersichtWidget(item, mod, hostEl, runFn);
            } catch (err) {
              hostEl.style.top = '24px';
              hostEl.style.left = '24px';
              hostEl.style.color = '#ff6b6b';
              hostEl.style.fontSize = '12px';
              hostEl.style.background = 'rgba(0,0,0,0.65)';
              hostEl.style.padding = '8px 12px';
              hostEl.style.borderRadius = '8px';
              hostEl.textContent = 'Widget "' + item.name + '" error: ' + err.message;
            }
          }
        }

        function mountUebersichtWidget(item, mod, hostEl, runFn) {
          if (typeof mod.className === 'string') {
            const cls = css(mod.className);
            hostEl.classList.add(cls);
          }

          let state = mod.initialState ? Object.assign({}, mod.initialState) : { output: '' };
          let timerId = null;
          let destroyed = false;

          function dispatch(event) {
            if (destroyed) return;
            if (typeof mod.updateState === 'function') {
              state = mod.updateState(event, state) || state;
            } else {
              state = Object.assign({}, state, event);
            }
            paint();
          }

          function paint() {
            if (destroyed || typeof mod.render !== 'function') return;
            try {
              const out = mod.render(state, dispatch);
              hostEl.innerHTML = '';
              if (typeof out === 'string') {
                hostEl.innerHTML = out;
              } else {
                hostEl.appendChild(renderVNode(out));
              }
            } catch (e) {
              hostEl.textContent = 'Render error: ' + e.message;
            }
          }

          function tick() {
            if (destroyed || powerPaused) return;
            if (typeof mod.command === 'string' && mod.command.length > 0) {
              runFn(mod.command)
                .then(output => dispatch({ type: 'UB/COMMAND_RAN', output, error: null }))
                .catch(err => dispatch({ type: 'UB/COMMAND_RAN', output: '', error: err.message }));
            } else if (typeof mod.command === 'function') {
              try { mod.command(dispatch); } catch (e) { dispatch({ error: e.message }); }
            } else {
              paint();
            }
          }

          function schedule() {
            if (timerId !== null) { clearInterval(timerId); timerId = null; }
            const freq = mod.refreshFrequency;
            if (freq === false || freq === 0) return;
            const baseMs = Math.max(1000, Number(freq) || 5000);
            const scaledMs = Math.round(baseMs * powerMultiplier);
            timerId = setInterval(tick, scaledMs);
          }

          paint();
          if (!powerPaused) {
            tick();
            schedule();
          }

          activeRuntimes.push({
            id: item.id,
            forceRefresh() { tick(); },
            pause() {
              if (timerId !== null) { clearInterval(timerId); timerId = null; }
            },
            resume() {
              tick();
              schedule();
            },
            reschedule() {
              schedule();
            },
            destroy() {
              destroyed = true;
              if (timerId !== null) { clearInterval(timerId); timerId = null; }
            }
          });
        }

        window.addEventListener('DOMContentLoaded', loadWidgets);
      })();
      </script>
    </body>
    </html>
    """#
}
