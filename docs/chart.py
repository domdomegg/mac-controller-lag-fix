# Generates docs/lag-chart-{light,dark}.svg: median lag between two pads, default vs with fix, per A/B cycle.
data = [(1, 495, 15), (2, 405, 15), (3, 361, 15)]   # padlag flips 3 20 (docs/evidence.md)
themes = {
    'light': dict(bg='#ffffff', text='#191919', muted='#666666', grid='#e5e5e5', s1='#f47230', s2='#257de0'),
    'dark':  dict(bg='#0d1117', text='#efefef', muted='#9c9c9c', grid='#30363d', s1='#e76624', s2='#338ced'),
}
W, H = 760, 380
L, R, T, B = 64, 24, 92, 56          # plot margins
pw, ph = W - L - R, H - T - B
ymax = 600
y = lambda v: T + ph - v / ymax * ph
for name, c in themes.items():
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="-apple-system, BlinkMacSystemFont, Segoe UI, Helvetica, Arial, sans-serif">',
         f'<rect width="{W}" height="{H}" fill="{c["bg"]}" rx="8"/>',
         f'<text x="{L - 40}" y="34" font-size="20" font-weight="600" fill="{c["text"]}">Input lag between two controllers pressed together</text>',
         f'<text x="{L - 40}" y="58" font-size="14" fill="{c["muted"]}">Median per test cycle (lower is better). Default macOS settings vs with the fix applied.</text>']
    # legend
    lx = W - R - 250
    for i, (lab, col) in enumerate([('Default', c['s1']), ('With fix', c['s2'])]):
        o.append(f'<rect x="{lx + i * 110}" y="72" width="12" height="12" rx="3" fill="{col}"/><text x="{lx + i * 110 + 18}" y="82" font-size="13" fill="{c["text"]}">{lab}</text>')
    # grid + y axis
    for v in range(0, ymax + 1, 100):
        o.append(f'<line x1="{L}" x2="{W - R}" y1="{y(v):.1f}" y2="{y(v):.1f}" stroke="{c["grid"]}" stroke-width="1"/>')
        o.append(f'<text x="{L - 10}" y="{y(v) + 4:.1f}" font-size="12" text-anchor="end" fill="{c["muted"]}">{v} ms</text>')
    gw = pw / len(data); bw = 56; gap = 2
    for i, (cyc, d, f) in enumerate(data):
        cx = L + gw * i + gw / 2
        for j, (v, col) in enumerate([(d, c['s1']), (f, c['s2'])]):
            x = cx - bw - gap / 2 if j == 0 else cx + gap / 2
            top = y(v); h = T + ph - top; r = min(4, h)
            # rounded top only, square at the baseline
            o.append(f'<path d="M{x:.1f},{T + ph:.1f} V{top + r:.1f} Q{x:.1f},{top:.1f} {x + r:.1f},{top:.1f} H{x + bw - r:.1f} Q{x + bw:.1f},{top:.1f} {x + bw:.1f},{top + r:.1f} V{T + ph:.1f} Z" fill="{col}"/>')
            o.append(f'<text x="{x + bw / 2:.1f}" y="{top - 8:.1f}" font-size="14" font-weight="600" text-anchor="middle" fill="{c["text"]}">{v} ms</text>')
        o.append(f'<text x="{cx:.1f}" y="{T + ph + 24:.1f}" font-size="13" text-anchor="middle" fill="{c["muted"]}">Cycle {cyc}</text>')
    o.append(f'<line x1="{L}" x2="{W - R}" y1="{T + ph}" y2="{T + ph}" stroke="{c["muted"]}" stroke-width="1"/>')
    o.append('</svg>')
    open(f'lag-chart-{name}.svg', 'w').write('\n'.join(o))
print('ok')
