# Benchmark: cold-cache load time (ms, lower is better)

These numbers come from a single macOS run. The date, hardware and build of that run are not recorded. The bun column is WebKit loading the Bun reader's stripped HTML from 127.0.0.1:7777, so it includes the Bun fetch and strip, but no subresources (scripts, styles, images). Differences between single runs may be noise.

webkit = plain WebKit, webkit+block = with tracker blocking, bun = Bun reader (HTML only, no JS/CSS). `-` = failed.

| URL | webkit | webkit+block | bun |
|---|---|---|---|
| https://example.com/ | 349 | 114 | 249 |
| https://news.ycombinator.com/ | 1371 | 1471 | 1444 |
| https://en.wikipedia.org/wiki/WebKit | 257 | 317 | 207 |
| https://search.flisk.si/ | 512 | 379 | 505 |
| https://www.bbc.com/news | 447 | 345 | 270 |
| https://edition.cnn.com/ | 1779 | 1607 | 412 |
| https://www.theverge.com/ | 1397 | 540 | 786 |
| **average** | 873 | 682 | 553 |
