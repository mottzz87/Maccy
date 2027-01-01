#!/usr/bin/env python3
"""Generate appcast.xml (single latest item) for the mottzz87 Maccy fork.

Usage: generate_appcast.py --version 3.0.90 --build 10090 --zip Maccy-3.0.90.zip \
         --url https://github.com/mottzz87/Maccy/releases/download/v3.0.90/Maccy-3.0.90.zip \
         --signature <base64 EdDSA signature> --out appcast.xml
"""
import argparse
import email.utils
import os
import xml.sax.saxutils as sax


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--zip", required=True)
    p.add_argument("--url", required=True)
    p.add_argument("--signature", required=True)
    p.add_argument("--out", default="appcast.xml")
    a = p.parse_args()

    length = os.path.getsize(a.zip)
    if length <= 0:
        raise SystemExit(f"zip is empty: {a.zip}")
    pub_date = email.utils.formatdate(localtime=False, usegmt=True)
    esc = sax.escape
    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>Maccy (mottzz87 fork)</title>
    <link>https://raw.githubusercontent.com/mottzz87/Maccy/master/appcast.xml</link>
    <description>Most recent changes with links to updates for the mottzz87 fork of Maccy.</description>
    <language>en</language>
    <item>
      <title>{esc(a.version)}</title>
      <description>
        <![CDATA[
          <ul>
            <li>mottzz87 fork automatic release from master.</li>
            <li>Forked from p0deje/Maccy with thanks; MIT License retained.</li>
          </ul>
        ]]>
      </description>
      <pubDate>{pub_date}</pubDate>
      <releaseNotesLink>https://github.com/mottzz87/Maccy/releases/tag/v{esc(a.version)}</releaseNotesLink>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <enclosure
        url="{esc(a.url, {'"': '&quot;'})}"
        sparkle:version="{esc(a.build)}"
        sparkle:shortVersionString="{esc(a.version)}"
        sparkle:edSignature="{esc(a.signature)}"
        length="{length}"
        type="application/octet-stream"
      />
    </item>
  </channel>
</rss>
"""
    with open(a.out, "w", encoding="utf-8") as f:
        f.write(xml)
    print(f"wrote {a.out}: version={a.version} build={a.build} length={length}")


if __name__ == "__main__":
    main()
