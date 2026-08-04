const std = @import("std");
const Io = std.Io;
const url = @import("url.zig");

/// Check if a MIME type corresponds to a Gherkin feature file
pub fn isGherkinFile(mime_type: []const u8) bool {
    return std.mem.startsWith(u8, mime_type, "text/x-gherkin");
}

/// HTML template for Gherkin preview page
/// Usage in Zig: format with the following arguments:
///   {0s} = page title (filename)
///   {1s} = parent directory URL
///   {2s} = filename
///   {3s} = file size string
///   {4s} = mime type
///   {5s} = raw gherkin content (JS-escaped for parsing)
///   {6s} = raw gherkin content (HTML-escaped for source view)
///   {7s} = edit URL (link to the web editor)
pub const gherkin_preview_template =
    \\<!DOCTYPE html>
    \\<html lang="en">
    \\<head>
    \\  <meta charset="utf-8">
    \\  <meta name="viewport" content="width=device-width, initial-scale=1.0">
    \\  <meta name="color-scheme" content="light dark">
    \\  <title>{0s} - Gherkin Preview</title>
    \\  <!-- Highlight.js for source view -->
    \\  <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/styles/github.min.css" id="hljs-theme">
    \\  <script src="https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/highlight.min.js"></script>
    \\  <script src="https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/languages/gherkin.min.js"></script>
    \\  <style>
    \\    :root {{
    \\      --bg-color: #ffffff;
    \\      --text-color: #24292e;
    \\      --text-secondary: #666;
    \\      --border-color: #e2e8f0;
    \\      --header-gradient-start: #10b981;
    \\      --header-gradient-end: #059669;
    \\      --header-text: #ffffff;
    \\      --card-bg: #ffffff;
    \\      --card-border: #e2e8f0;
    \\      --card-shadow: rgba(0,0,0,0.06);
    \\      --code-bg: #f6f8fa;
    \\      --code-border: #d0d7de;
    \\      --tag-bg: #dbeafe;
    \\      --tag-color: #1e40af;
    \\      --tag-border: #93c5fd;
    \\      --given-color: #2563eb;
    \\      --when-color: #d97706;
    \\      --then-color: #059669;
    \\      --and-color: #6b7280;
    \\      --star-color: #7c3aed;
    \\      --keyword-bg: rgba(0,0,0,0.04);
    \\      --table-header-bg: #f1f5f9;
    \\      --table-border: #d0d7de;
    \\      --table-row-alt: #f8fafc;
    \\      --docstring-bg: #fefce8;
    \\      --docstring-border: #fde047;
    \\      --rule-bg: #f8fafc;
    \\      --rule-border: #cbd5e1;
    \\      --error-bg: #fef2f2;
    \\      --error-border: #fca5a5;
    \\      --error-color: #dc2626;
    \\      --scrollbar-thumb: #cbd5e1;
    \\      --scrollbar-track: #f1f5f9;
    \\      --btn-bg: rgba(255,255,255,0.15);
    \\      --btn-border: rgba(255,255,255,0.25);
    \\      --btn-hover-bg: rgba(255,255,255,0.25);
    \\    }}
    \\    body.dark-mode {{
    \\      --bg-color: #0d1117;
    \\      --text-color: #c9d1d9;
    \\      --text-secondary: #8b949e;
    \\      --border-color: #30363d;
    \\      --header-gradient-start: #10b981;
    \\      --header-gradient-end: #059669;
    \\      --header-text: #ffffff;
    \\      --card-bg: #161b22;
    \\      --card-border: #30363d;
    \\      --card-shadow: rgba(0,0,0,0.3);
    \\      --code-bg: #161b22;
    \\      --code-border: #30363d;
    \\      --tag-bg: #1e3a5f;
    \\      --tag-color: #93c5fd;
    \\      --tag-border: #2563eb;
    \\      --given-color: #60a5fa;
    \\      --when-color: #fbbf24;
    \\      --then-color: #34d399;
    \\      --and-color: #9ca3af;
    \\      --star-color: #a78bfa;
    \\      --keyword-bg: rgba(255,255,255,0.06);
    \\      --table-header-bg: #1c2128;
    \\      --table-border: #30363d;
    \\      --table-row-alt: #0d1117;
    \\      --docstring-bg: #1a1a0e;
    \\      --docstring-border: #854d0e;
    \\      --rule-bg: #161b22;
    \\      --rule-border: #30363d;
    \\      --error-bg: #1a0e0e;
    \\      --error-border: #7f1d1d;
    \\      --error-color: #f87171;
    \\      --scrollbar-thumb: #30363d;
    \\      --scrollbar-track: #0d1117;
    \\      --btn-bg: rgba(255,255,255,0.1);
    \\      --btn-border: rgba(255,255,255,0.2);
    \\      --btn-hover-bg: rgba(255,255,255,0.2);
    \\    }}
    \\    * {{ box-sizing: border-box; }}
    \\    html, body {{ margin: 0; padding: 0; }}
    \\    body {{
    \\      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    \\      background-color: var(--bg-color);
    \\      color: var(--text-color);
    \\      transition: background-color 0.3s, color 0.3s;
    \\      line-height: 1.6;
    \\    }}
    \\    ::-webkit-scrollbar {{ width: 8px; height: 8px; }}
    \\    ::-webkit-scrollbar-track {{ background: var(--scrollbar-track); }}
    \\    ::-webkit-scrollbar-thumb {{ background: var(--scrollbar-thumb); border-radius: 4px; }}
    \\    ::-webkit-scrollbar-thumb:hover {{ background: var(--text-secondary); }}
    \\    .header {{
    \\      background: linear-gradient(135deg, var(--header-gradient-start) 0%, var(--header-gradient-end) 100%);
    \\      color: var(--header-text);
    \\      padding: 0;
    \\      box-shadow: 0 2px 8px rgba(0,0,0,0.15);
    \\      position: sticky;
    \\      top: 0;
    \\      z-index: 100;
    \\    }}
    \\    .header-content {{
    \\      max-width: 1200px;
    \\      margin: 0 auto;
    \\      padding: 16px 24px;
    \\      display: flex;
    \\      align-items: center;
    \\      justify-content: space-between;
    \\      flex-wrap: wrap;
    \\      gap: 12px;
    \\    }}
    \\    .header-left {{ display: flex; align-items: center; gap: 16px; }}
    \\    .header-title {{
    \\      font-size: 1.25rem;
    \\      font-weight: 600;
    \\      display: flex;
    \\      align-items: center;
    \\      gap: 10px;
    \\    }}
    \\    .header-title .icon {{ font-size: 1.4rem; }}
    \\    .back-btn {{
    \\      display: inline-flex;
    \\      align-items: center;
    \\      gap: 6px;
    \\      padding: 8px 16px;
    \\      background: var(--btn-bg);
    \\      border: 1px solid var(--btn-border);
    \\      border-radius: 6px;
    \\      color: var(--header-text);
    \\      text-decoration: none;
    \\      font-size: 0.875rem;
    \\      font-weight: 500;
    \\      transition: all 0.2s;
    \\    }}
    \\    .back-btn:hover {{ background: var(--btn-hover-bg); transform: translateY(-1px); }}
    \\    .header-right {{ display: flex; align-items: center; gap: 12px; }}
    \\    .header-meta {{
    \\      font-size: 0.8125rem;
    \\      opacity: 0.9;
    \\      display: flex;
    \\      gap: 16px;
    \\    }}
    \\    .header-meta span {{ display: flex; align-items: center; gap: 4px; }}
    \\    .header-btn {{
    \\      padding: 8px 12px;
    \\      background: var(--btn-bg);
    \\      border: 1px solid var(--btn-border);
    \\      border-radius: 6px;
    \\      color: var(--header-text);
    \\      font-size: 0.875rem;
    \\      cursor: pointer;
    \\      transition: all 0.2s;
    \\    }}
    \\    .header-btn:hover {{ background: var(--btn-hover-bg); }}
    \\    .edit-btn {{
    \\      padding: 8px 12px;
    \\      background: var(--btn-bg);
    \\      border: 1px solid var(--btn-border);
    \\      border-radius: 6px;
    \\      color: var(--header-text);
    \\      text-decoration: none;
    \\      font-size: 0.875rem;
    \\      cursor: pointer;
    \\      transition: all 0.2s;
    \\    }}
    \\    .edit-btn:hover {{ background: var(--btn-hover-bg); }}
    \\    .container {{
    \\      max-width: 1200px;
    \\      margin: 0 auto;
    \\      padding: 24px;
    \\    }}
    \\    /* Rendered view styles */
    \\    .feature-card {{
    \\      background: var(--card-bg);
    \\      border: 1px solid var(--card-border);
    \\      border-radius: 12px;
    \\      box-shadow: 0 1px 3px var(--card-shadow);
    \\      overflow: hidden;
    \\      margin-bottom: 20px;
    \\    }}
    \\    .feature-header {{
    \\      padding: 20px 24px;
    \\      border-bottom: 1px solid var(--card-border);
    \\    }}
    \\    .feature-keyword {{
    \\      font-size: 0.75rem;
    \\      font-weight: 700;
    \\      text-transform: uppercase;
    \\      letter-spacing: 0.05em;
    \\      color: var(--then-color);
    \\      margin-bottom: 4px;
    \\    }}
    \\    .feature-name {{
    \\      font-size: 1.5rem;
    \\      font-weight: 700;
    \\      margin: 0;
    \\    }}
    \\    .feature-description {{
    \\      margin-top: 8px;
    \\      color: var(--text-secondary);
    \\      white-space: pre-wrap;
    \\      font-size: 0.9375rem;
    \\    }}
    \\    .feature-body {{ padding: 16px 24px 24px; }}
    \\    .tags {{ display: flex; flex-wrap: wrap; gap: 6px; margin-bottom: 12px; }}
    \\    .tag {{
    \\      display: inline-block;
    \\      padding: 2px 10px;
    \\      background: var(--tag-bg);
    \\      color: var(--tag-color);
    \\      border: 1px solid var(--tag-border);
    \\      border-radius: 12px;
    \\      font-size: 0.75rem;
    \\      font-weight: 600;
    \\      font-family: ui-monospace, SFMono-Regular, "SF Mono", Consolas, monospace;
    \\    }}
    \\    .scenario-card {{
    \\      border: 1px solid var(--card-border);
    \\      border-radius: 8px;
    \\      margin-bottom: 16px;
    \\      overflow: hidden;
    \\    }}
    \\    .scenario-card:last-child {{ margin-bottom: 0; }}
    \\    .scenario-header {{
    \\      padding: 12px 16px;
    \\      background: var(--keyword-bg);
    \\      border-bottom: 1px solid var(--card-border);
    \\      display: flex;
    \\      align-items: center;
    \\      gap: 8px;
    \\    }}
    \\    .scenario-keyword {{
    \\      font-size: 0.75rem;
    \\      font-weight: 700;
    \\      text-transform: uppercase;
    \\      letter-spacing: 0.05em;
    \\      color: var(--given-color);
    \\    }}
    \\    .scenario-name {{
    \\      font-weight: 600;
    \\      font-size: 1rem;
    \\    }}
    \\    .scenario-body {{ padding: 12px 16px; }}
    \\    .scenario-description {{
    \\      color: var(--text-secondary);
    \\      white-space: pre-wrap;
    \\      font-size: 0.875rem;
    \\      margin-bottom: 12px;
    \\    }}
    \\    .step {{
    \\      display: flex;
    \\      align-items: baseline;
    \\      gap: 8px;
    \\      padding: 4px 0;
    \\      font-size: 0.9375rem;
    \\    }}
    \\    .step-keyword {{
    \\      font-weight: 700;
    \\      white-space: nowrap;
    \\      min-width: 50px;
    \\    }}
    \\    .step-keyword.given {{ color: var(--given-color); }}
    \\    .step-keyword.when {{ color: var(--when-color); }}
    \\    .step-keyword.then {{ color: var(--then-color); }}
    \\    .step-keyword.and, .step-keyword.but {{ color: var(--and-color); }}
    \\    .step-keyword.star {{ color: var(--star-color); }}
    \\    .step-text {{ flex: 1; }}
    \\    .data-table {{
    \\      margin: 8px 0 8px 58px;
    \\      border-collapse: collapse;
    \\      font-size: 0.8125rem;
    \\      font-family: ui-monospace, SFMono-Regular, "SF Mono", Consolas, monospace;
    \\      width: auto;
    \\    }}
    \\    .data-table th, .data-table td {{
    \\      padding: 6px 12px;
    \\      border: 1px solid var(--table-border);
    \\      text-align: left;
    \\    }}
    \\    .data-table th {{
    \\      background: var(--table-header-bg);
    \\      font-weight: 600;
    \\    }}
    \\    .data-table tr:nth-child(even) td {{ background: var(--table-row-alt); }}
    \\    .docstring {{
    \\      margin: 8px 0 8px 58px;
    \\      padding: 12px 16px;
    \\      background: var(--docstring-bg);
    \\      border: 1px solid var(--docstring-border);
    \\      border-radius: 6px;
    \\      font-family: ui-monospace, SFMono-Regular, "SF Mono", Consolas, monospace;
    \\      font-size: 0.8125rem;
    \\      white-space: pre-wrap;
    \\      overflow-x: auto;
    \\    }}
    \\    .docstring-media-type {{
    \\      font-size: 0.6875rem;
    \\      color: var(--text-secondary);
    \\      margin-bottom: 4px;
    \\      font-weight: 600;
    \\    }}
    \\    .examples-section {{
    \\      margin-top: 12px;
    \\      padding-top: 12px;
    \\      border-top: 1px dashed var(--card-border);
    \\    }}
    \\    .examples-title {{
    \\      font-size: 0.8125rem;
    \\      font-weight: 700;
    \\      text-transform: uppercase;
    \\      letter-spacing: 0.05em;
    \\      color: var(--text-secondary);
    \\      margin-bottom: 8px;
    \\    }}
    \\    .background-section {{
    \\      border: 1px solid var(--card-border);
    \\      border-radius: 8px;
    \\      margin-bottom: 16px;
    \\      overflow: hidden;
    \\      border-left: 3px solid var(--and-color);
    \\    }}
    \\    .background-header {{
    \\      padding: 10px 16px;
    \\      background: var(--keyword-bg);
    \\      border-bottom: 1px solid var(--card-border);
    \\      font-weight: 700;
    \\      font-size: 0.8125rem;
    \\      text-transform: uppercase;
    \\      letter-spacing: 0.05em;
    \\      color: var(--text-secondary);
    \\    }}
    \\    .background-body {{ padding: 12px 16px; }}
    \\    .rule-section {{
    \\      background: var(--rule-bg);
    \\      border: 1px solid var(--rule-border);
    \\      border-radius: 8px;
    \\      margin-bottom: 16px;
    \\      overflow: hidden;
    \\    }}
    \\    .rule-header {{
    \\      padding: 12px 16px;
    \\      border-bottom: 1px solid var(--rule-border);
    \\      display: flex;
    \\      align-items: center;
    \\      gap: 8px;
    \\    }}
    \\    .rule-keyword {{
    \\      font-size: 0.75rem;
    \\      font-weight: 700;
    \\      text-transform: uppercase;
    \\      letter-spacing: 0.05em;
    \\      color: var(--star-color);
    \\    }}
    \\    .rule-name {{ font-weight: 600; }}
    \\    .rule-body {{ padding: 16px; }}
    \\    .parse-error {{
    \\      background: var(--error-bg);
    \\      border: 1px solid var(--error-border);
    \\      color: var(--error-color);
    \\      border-radius: 8px;
    \\      padding: 16px 20px;
    \\      margin-bottom: 20px;
    \\      font-size: 0.875rem;
    \\    }}
    \\    .parse-error strong {{ display: block; margin-bottom: 4px; }}
    \\    /* Source view */
    \\    .source-view {{ display: none; }}
    \\    .source-view.active {{ display: block; }}
    \\    .rendered-view.active {{ display: block; }}
    \\    .rendered-view {{ display: none; }}
    \\    .source-content {{
    \\      background: var(--code-bg);
    \\      border: 1px solid var(--code-border);
    \\      border-radius: 12px;
    \\      overflow: hidden;
    \\    }}
    \\    .source-content pre {{
    \\      margin: 0;
    \\      padding: 24px;
    \\      overflow-x: auto;
    \\      font-size: 14px;
    \\      line-height: 1.6;
    \\    }}
    \\    .source-content code {{
    \\      font-family: ui-monospace, SFMono-Regular, "SF Mono", Consolas, "Liberation Mono", Menlo, monospace;
    \\    }}
    \\    .hljs {{ background: transparent; padding: 0; }}
    \\    .stats {{
    \\      display: flex;
    \\      gap: 16px;
    \\      margin-bottom: 20px;
    \\      flex-wrap: wrap;
    \\    }}
    \\    .stat-badge {{
    \\      display: inline-flex;
    \\      align-items: center;
    \\      gap: 6px;
    \\      padding: 6px 14px;
    \\      background: var(--card-bg);
    \\      border: 1px solid var(--card-border);
    \\      border-radius: 20px;
    \\      font-size: 0.8125rem;
    \\      color: var(--text-secondary);
    \\    }}
    \\    .stat-badge .num {{ font-weight: 700; color: var(--text-color); }}
    \\    @media (max-width: 640px) {{
    \\      .header-content {{ padding: 12px 16px; }}
    \\      .header-title {{ font-size: 1rem; }}
    \\      .container {{ padding: 16px; }}
    \\      .header-meta {{ display: none; }}
    \\      .data-table {{ margin-left: 0; }}
    \\      .docstring {{ margin-left: 0; }}
    \\    }}
    \\  </style>
    \\</head><body>
    \\  <header class="header">
    \\    <div class="header-content">
    \\      <div class="header-left">
    \\        <a href="{1s}" class="back-btn">
    \\          <span>←</span> Back
    \\        </a>
    \\        <div class="header-title">
    \\          <span class="icon">🥒</span>
    \\          <span>{2s}</span>
    \\        </div>
    \\      </div>
    \\      <div class="header-right">
    \\        <div class="header-meta">
    \\          <span>{4s}</span>
    \\          <span>{3s}</span>
    \\        </div>
    \\        <a href="{7s}" class="edit-btn" target="_blank" title="Edit in editor">✏️ Edit</a>
    \\        <button class="header-btn" onclick="toggleView()" id="viewToggle">📝 Source</button>
    \\        <button class="header-btn" onclick="toggleTheme()" id="themeToggle">🌙 Dark</button>
    \\      </div>
    \\    </div>
    \\  </header>
    \\  <div class="container">
    \\    <div class="rendered-view active" id="renderedView"></div>
    \\    <div class="source-view" id="sourceView">
    \\      <div class="source-content">
    \\        <pre><code class="language-gherkin">{6s}</code></pre>
    \\      </div>
    \\    </div>
    \\  </div>
    \\  <script type="module">
    \\    const gherkinContent = "{5s}";
    \\    const container = document.getElementById('renderedView');
    \\
    \\    function esc(s) {{
    \\      const d = document.createElement('div');
    \\      d.textContent = s;
    \\      return d.innerHTML;
    \\    }}
    \\
    \\    function keywordClass(kw) {{
    \\      const k = kw.trim().toLowerCase();
    \\      if (k === 'given') return 'given';
    \\      if (k === 'when') return 'when';
    \\      if (k === 'then') return 'then';
    \\      if (k === 'and' || k === 'but') return 'and';
    \\      return 'star';
    \\    }}
    \\
    \\    function renderTags(tags) {{
    \\      if (!tags || tags.length === 0) return '';
    \\      return '<div class="tags">' + tags.map(t => '<span class="tag">' + esc(t.name) + '</span>').join('') + '</div>';
    \\    }}
    \\
    \\    function renderDataTable(dt) {{
    \\      if (!dt || !dt.rows || dt.rows.length === 0) return '';
    \\      let html = '<table class="data-table">';
    \\      dt.rows.forEach((row, i) => {{
    \\        html += '<tr>';
    \\        const tag = i === 0 ? 'th' : 'td';
    \\        row.cells.forEach(cell => {{
    \\          html += '<' + tag + '>' + esc(cell.value) + '</' + tag + '>';
    \\        }});
    \\        html += '</tr>';
    \\      }});
    \\      html += '</table>';
    \\      return html;
    \\    }}
    \\
    \\    function renderDocString(ds) {{
    \\      if (!ds) return '';
    \\      let html = '<div class="docstring">';
    \\      if (ds.mediaType) {{
    \\        html += '<div class="docstring-media-type">' + esc(ds.mediaType) + '</div>';
    \\      }}
    \\      html += esc(ds.content);
    \\      html += '</div>';
    \\      return html;
    \\    }}
    \\
    \\    function renderSteps(steps) {{
    \\      if (!steps || steps.length === 0) return '';
    \\      let html = '';
    \\      for (const step of steps) {{
    \\        const cls = keywordClass(step.keyword);
    \\        html += '<div class="step">';
    \\        html += '<span class="step-keyword ' + cls + '">' + esc(step.keyword.trim()) + '</span>';
    \\        html += '<span class="step-text">' + esc(step.text) + '</span>';
    \\        html += '</div>';
    \\        html += renderDataTable(step.dataTable);
    \\        html += renderDocString(step.docString);
    \\      }}
    \\      return html;
    \\    }}
    \\
    \\    function renderExamples(examples) {{
    \\      if (!examples || examples.length === 0) return '';
    \\      let html = '';
    \\      for (const ex of examples) {{
    \\        html += '<div class="examples-section">';
    \\        html += renderTags(ex.tags);
    \\        html += '<div class="examples-title">Examples' + (ex.name ? ': ' + esc(ex.name) : '') + '</div>';
    \\        if (ex.tableHeader && ex.tableBody) {{
    \\          html += '<table class="data-table"><tr>';
    \\          ex.tableHeader.cells.forEach(c => {{ html += '<th>' + esc(c.value) + '</th>'; }});
    \\          html += '</tr>';
    \\          ex.tableBody.forEach(row => {{
    \\            html += '<tr>';
    \\            row.cells.forEach(c => {{ html += '<td>' + esc(c.value) + '</td>'; }});
    \\            html += '</tr>';
    \\          }});
    \\          html += '</table>';
    \\        }}
    \\        html += '</div>';
    \\      }}
    \\      return html;
    \\    }}
    \\
    \\    function renderBackground(bg) {{
    \\      let html = '<div class="background-section">';
    \\      html += '<div class="background-header">Background' + (bg.name ? ': ' + esc(bg.name) : '') + '</div>';
    \\      html += '<div class="background-body">';
    \\      html += renderSteps(bg.steps);
    \\      html += '</div></div>';
    \\      return html;
    \\    }}
    \\
    \\    function renderScenario(sc) {{
    \\      let html = '<div class="scenario-card">';
    \\      html += '<div class="scenario-header">';
    \\      html += '<span class="scenario-keyword">' + (sc.keyword ? esc(sc.keyword) : 'Scenario') + '</span>';
    \\      html += '<span class="scenario-name">' + esc(sc.name) + '</span>';
    \\      html += '</div>';
    \\      html += '<div class="scenario-body">';
    \\      html += renderTags(sc.tags);
    \\      if (sc.description && sc.description.trim()) {{
    \\        html += '<div class="scenario-description">' + esc(sc.description.trim()) + '</div>';
    \\      }}
    \\      html += renderSteps(sc.steps);
    \\      html += renderExamples(sc.examples);
    \\      html += '</div></div>';
    \\      return html;
    \\    }}
    \\
    \\    function renderRule(rule) {{
    \\      let html = '<div class="rule-section">';
    \\      html += '<div class="rule-header">';
    \\      html += '<span class="rule-keyword">Rule</span>';
    \\      html += '<span class="rule-name">' + esc(rule.name) + '</span>';
    \\      html += '</div>';
    \\      html += '<div class="rule-body">';
    \\      html += renderTags(rule.tags);
    \\      if (rule.children) {{
    \\        for (const child of rule.children) {{
    \\          if (child.background) html += renderBackground(child.background);
    \\          if (child.scenario) html += renderScenario(child.scenario);
    \\        }}
    \\      }}
    \\      html += '</div></div>';
    \\      return html;
    \\    }}
    \\
    \\    function countScenarios(feature) {{
    \\      let count = 0;
    \\      let stepCount = 0;
    \\      if (!feature || !feature.children) return {{ scenarios: 0, steps: 0 }};
    \\      for (const child of feature.children) {{
    \\        if (child.scenario) {{
    \\          count++;
    \\          stepCount += (child.scenario.steps || []).length;
    \\        }}
    \\        if (child.background) {{
    \\          stepCount += (child.background.steps || []).length;
    \\        }}
    \\        if (child.rule && child.rule.children) {{
    \\          for (const rc of child.rule.children) {{
    \\            if (rc.scenario) {{
    \\              count++;
    \\              stepCount += (rc.scenario.steps || []).length;
    \\            }}
    \\            if (rc.background) {{
    \\              stepCount += (rc.background.steps || []).length;
    \\            }}
    \\          }}
    \\        }}
    \\      }}
    \\      return {{ scenarios: count, steps: stepCount }};
    \\    }}
    \\
    \\    function renderFeature(feature) {{
    \\      let html = '<div class="feature-card">';
    \\      html += '<div class="feature-header">';
    \\      html += renderTags(feature.tags);
    \\      html += '<div class="feature-keyword">Feature</div>';
    \\      html += '<h1 class="feature-name">' + esc(feature.name) + '</h1>';
    \\      if (feature.description && feature.description.trim()) {{
    \\        html += '<div class="feature-description">' + esc(feature.description.trim()) + '</div>';
    \\      }}
    \\      html += '</div>';
    \\      html += '<div class="feature-body">';
    \\      if (feature.children) {{
    \\        for (const child of feature.children) {{
    \\          if (child.background) html += renderBackground(child.background);
    \\          if (child.scenario) html += renderScenario(child.scenario);
    \\          if (child.rule) html += renderRule(child.rule);
    \\        }}
    \\      }}
    \\      html += '</div></div>';
    \\      return html;
    \\    }}
    \\
    \\    try {{
    \\      const Gherkin = await import('https://esm.sh/@cucumber/gherkin@42.0.0');
    \\      let _id = 0;
    \\      const newId = () => String(_id++);
    \\      const builder = new Gherkin.AstBuilder(newId);
    \\      const matcher = new Gherkin.GherkinClassicTokenMatcher();
    \\      const parser = new Gherkin.Parser(builder, matcher);
    \\      const doc = parser.parse(gherkinContent);
    \\
    \\      if (doc.feature) {{
    \\        const stats = countScenarios(doc.feature);
    \\        let statsHtml = '<div class="stats">';
    \\        statsHtml += '<span class="stat-badge">🎬 <span class="num">' + stats.scenarios + '</span> scenario' + (stats.scenarios !== 1 ? 's' : '') + '</span>';
    \\        statsHtml += '<span class="stat-badge">👣 <span class="num">' + stats.steps + '</span> step' + (stats.steps !== 1 ? 's' : '') + '</span>';
    \\        if (doc.feature.language) {{
    \\          statsHtml += '<span class="stat-badge">🌐 <span class="num">' + esc(doc.feature.language) + '</span></span>';
    \\        }}
    \\        statsHtml += '</div>';
    \\        container.innerHTML = statsHtml + renderFeature(doc.feature);
    \\      }} else {{
    \\        container.innerHTML = '<div class="parse-error"><strong>⚠️ Empty Feature</strong>No feature found in this file.</div>';
    \\      }}
    \\    }} catch (e) {{
    \\      container.innerHTML = '<div class="parse-error"><strong>⚠️ Parse Error</strong>' + esc(String(e.message || e)) + '</div>'
    \\        + '<p style="color:var(--text-secondary);font-size:0.875rem;">Switch to Source view to see the raw content.</p>';
    \\    }}
    \\
    \\    // Highlight source view
    \\    hljs.highlightAll();
    \\
    \\    // View toggle
    \\    window.toggleView = function() {{
    \\      const rendered = document.getElementById('renderedView');
    \\      const source = document.getElementById('sourceView');
    \\      const btn = document.getElementById('viewToggle');
    \\      if (rendered.classList.contains('active')) {{
    \\        rendered.classList.remove('active');
    \\        source.classList.add('active');
    \\        btn.textContent = '👁 Rendered';
    \\      }} else {{
    \\        source.classList.remove('active');
    \\        rendered.classList.add('active');
    \\        btn.textContent = '📝 Source';
    \\      }}
    \\    }};
    \\
    \\    // Theme handling
    \\    window.toggleTheme = function() {{
    \\      const isDark = document.body.classList.toggle('dark-mode');
    \\      localStorage.setItem('theme', isDark ? 'dark' : 'light');
    \\      updateThemeUI();
    \\    }};
    \\    function updateThemeUI() {{
    \\      const isDark = document.body.classList.contains('dark-mode');
    \\      const btn = document.getElementById('themeToggle');
    \\      if (btn) btn.textContent = isDark ? '☀️ Light' : '🌙 Dark';
    \\      const hljsTheme = document.getElementById('hljs-theme');
    \\      if (hljsTheme) {{
    \\        hljsTheme.href = isDark
    \\          ? 'https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/styles/github-dark.min.css'
    \\          : 'https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.9.0/styles/github.min.css';
    \\      }}
    \\    }}
    \\    function initTheme() {{
    \\      const savedTheme = localStorage.getItem('theme');
    \\      if (savedTheme === 'dark') {{
    \\        document.body.classList.add('dark-mode');
    \\      }} else if (savedTheme === 'light') {{
    \\        document.body.classList.remove('dark-mode');
    \\      }} else if (window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches) {{
    \\        document.body.classList.add('dark-mode');
    \\      }}
    \\      updateThemeUI();
    \\    }}
    \\    initTheme();
    \\  </script>
    \\</body></html>
;

/// Format a file size for display
fn formatSize(buf: []u8, size: u64) []const u8 {
    if (size < 1024) {
        return std.fmt.bufPrint(buf, "{d} B", .{size}) catch "0 B";
    } else if (size < 1024 * 1024) {
        return std.fmt.bufPrint(buf, "{d:.1} KB", .{@as(f64, @floatFromInt(size)) / 1024}) catch "0 KB";
    } else if (size < 1024 * 1024 * 1024) {
        return std.fmt.bufPrint(buf, "{d:.1} MB", .{@as(f64, @floatFromInt(size)) / (1024 * 1024)}) catch "0 MB";
    } else {
        return std.fmt.bufPrint(buf, "{d:.1} GB", .{@as(f64, @floatFromInt(size)) / (1024 * 1024 * 1024)}) catch "0 GB";
    }
}

/// Escape a string for safe embedding in a JavaScript string literal
fn escapeForJs(allocator: std.mem.Allocator, input: []const u8) error{OutOfMemory}![]u8 {
    var escape_count: usize = 0;
    for (input) |c| {
        switch (c) {
            '\\', '"', '\n', '\r', '\t', '`', '$' => escape_count += 1,
            else => {},
        }
    }

    const result = try allocator.alloc(u8, input.len + escape_count);
    var i: usize = 0;
    for (input) |c| {
        switch (c) {
            '\\' => {
                result[i] = '\\';
                result[i + 1] = '\\';
                i += 2;
            },
            '"' => {
                result[i] = '\\';
                result[i + 1] = '"';
                i += 2;
            },
            '\n' => {
                result[i] = '\\';
                result[i + 1] = 'n';
                i += 2;
            },
            '\r' => {
                result[i] = '\\';
                result[i + 1] = 'r';
                i += 2;
            },
            '\t' => {
                result[i] = '\\';
                result[i + 1] = 't';
                i += 2;
            },
            '`' => {
                result[i] = '\\';
                result[i + 1] = '`';
                i += 2;
            },
            '$' => {
                result[i] = '\\';
                result[i + 1] = '$';
                i += 2;
            },
            else => {
                result[i] = c;
                i += 1;
            },
        }
    }

    return result;
}

/// Escape a string for safe embedding in HTML
fn escapeForHtml(allocator: std.mem.Allocator, input: []const u8) error{OutOfMemory}![]u8 {
    var escape_count: usize = 0;
    for (input) |c| {
        switch (c) {
            '&' => escape_count += 4,
            '<' => escape_count += 3,
            '>' => escape_count += 3,
            '"' => escape_count += 5,
            '\'' => escape_count += 5,
            else => {},
        }
    }

    const result = try allocator.alloc(u8, input.len + escape_count);
    var i: usize = 0;
    for (input) |c| {
        switch (c) {
            '&' => {
                @memcpy(result[i .. i + 5], "&amp;");
                i += 5;
            },
            '<' => {
                @memcpy(result[i .. i + 4], "&lt;");
                i += 4;
            },
            '>' => {
                @memcpy(result[i .. i + 4], "&gt;");
                i += 4;
            },
            '"' => {
                @memcpy(result[i .. i + 6], "&quot;");
                i += 6;
            },
            '\'' => {
                @memcpy(result[i .. i + 6], "&#x27;");
                i += 6;
            },
            else => {
                result[i] = c;
                i += 1;
            },
        }
    }

    return result;
}

/// Send a Gherkin feature file as an HTML preview page
pub fn renderGherkinPreview(
    io: Io,
    allocator: std.mem.Allocator,
    stream: Io.net.Stream,
    file_path: []const u8,
    dir_path: []const u8,
    file_content: []const u8,
    file_size: u64,
) !void {
    var write_buf: [65536]u8 = undefined;
    var stream_writer = stream.writer(io, &write_buf);

    // Send HTTP response headers
    try stream_writer.interface.writeAll("HTTP/1.1 200 OK\r\n");
    try stream_writer.interface.writeAll("Content-Type: text/html; charset=utf-8\r\n");
    try stream_writer.interface.writeAll("\r\n");

    const filename = std.fs.path.basename(file_path);

    // Build parent directory URL
    const parent_dir = blk: {
        if (std.mem.eql(u8, dir_path, ".") or dir_path.len == 0) {
            break :blk "/";
        }
        if (std.mem.startsWith(u8, dir_path, "/")) {
            break :blk dir_path;
        } else {
            const with_slash = try allocator.alloc(u8, dir_path.len + 1);
            with_slash[0] = '/';
            @memcpy(with_slash[1..], dir_path);
            break :blk with_slash;
        }
    };
    defer if (parent_dir.len > 1 and !std.mem.startsWith(u8, dir_path, "/")) allocator.free(parent_dir);

    // Format file size
    var size_buf: [32]u8 = undefined;
    const size_str = formatSize(&size_buf, file_size);

    // Escape content for JavaScript (for parsing)
    const escaped_content = try escapeForJs(allocator, file_content);
    defer allocator.free(escaped_content);

    // Escape content for HTML (for source view)
    const html_escaped_content = try escapeForHtml(allocator, file_content);
    defer allocator.free(html_escaped_content);

    // Escape filename for HTML
    var html_filename_buf: [1024]u8 = undefined;
    var html_filename_len: usize = 0;
    for (filename) |c| {
        switch (c) {
            '&' => {
                if (html_filename_len + 5 < html_filename_buf.len) {
                    @memcpy(html_filename_buf[html_filename_len .. html_filename_len + 5], "&amp;");
                    html_filename_len += 5;
                }
            },
            '<' => {
                if (html_filename_len + 4 < html_filename_buf.len) {
                    @memcpy(html_filename_buf[html_filename_len .. html_filename_len + 4], "&lt;");
                    html_filename_len += 4;
                }
            },
            '>' => {
                if (html_filename_len + 4 < html_filename_buf.len) {
                    @memcpy(html_filename_buf[html_filename_len .. html_filename_len + 4], "&gt;");
                    html_filename_len += 4;
                }
            },
            '"' => {
                if (html_filename_len + 6 < html_filename_buf.len) {
                    @memcpy(html_filename_buf[html_filename_len .. html_filename_len + 6], "&quot;");
                    html_filename_len += 6;
                }
            },
            else => {
                if (html_filename_len < html_filename_buf.len) {
                    html_filename_buf[html_filename_len] = c;
                    html_filename_len += 1;
                }
            },
        }
    }
    const html_filename = html_filename_buf[0..html_filename_len];

    // Build edit URL for the web editor
    const encoded_path = try url.encode(allocator, file_path);
    defer allocator.free(encoded_path);
    const edit_href = try std.fmt.allocPrint(allocator, "/__edit__?file={s}", .{encoded_path});
    defer allocator.free(edit_href);

    // Write the HTML response
    try stream_writer.interface.print(gherkin_preview_template, .{
        html_filename, // {0s} - page title
        parent_dir, // {1s} - parent directory URL
        html_filename, // {2s} - filename
        size_str, // {3s} - file size
        "text/x-gherkin", // {4s} - mime type
        escaped_content, // {5s} - raw gherkin content (JS-escaped)
        html_escaped_content, // {6s} - raw gherkin content (HTML-escaped)
        edit_href, // {7s} - edit URL
    });

    try stream_writer.interface.flush();
}
