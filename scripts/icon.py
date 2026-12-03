#!/usr/bin/env python3
"""Draws the app icon's picture, Assets/AppIcon.icon/Assets/beat.png: one heartbeat running
into a status light.

The line is drawn here, not taken from SF Symbols, whose license rules out app icons.

Needs rsvg-convert. The result is committed, so a build doesn't.
"""
import pathlib
import subprocess

LINE, GREEN = '#F2F2F5', '#32D74B'  # the menu's text color and its healthy dot
BEAT = [(148, 542), (330, 542), (410, 282), (530, 742), (612, 542), (700, 542)]
LIGHT, RADIUS, GLOW = (826, 542), 78, 203


def icon():
    x, y = LIGHT
    points = ' '.join(f'{a},{b}' for a, b in BEAT)
    # The glow goes under the line, so it doesn't tint the line's end.
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<defs><radialGradient id="glow"><stop offset="0" stop-color="{GREEN}" stop-opacity=".45"/><stop offset=".45" stop-color="{GREEN}" stop-opacity=".16"/><stop offset="1" stop-color="{GREEN}" stop-opacity="0"/></radialGradient></defs>
<circle cx="{x}" cy="{y}" r="{GLOW}" fill="url(#glow)"/>
<polyline points="{points}" fill="none" stroke="{LINE}" stroke-width="58" stroke-linecap="round" stroke-linejoin="round"/>
<circle cx="{x}" cy="{y}" r="{RADIUS}" fill="{GREEN}"/>
</svg>'''


if __name__ == '__main__':
    png = pathlib.Path(__file__).resolve().parent.parent / 'Assets/AppIcon.icon/Assets/beat.png'
    subprocess.run(['rsvg-convert', '-w', '1024', '-o', str(png)], input=icon().encode(), check=True)
    print(png)
