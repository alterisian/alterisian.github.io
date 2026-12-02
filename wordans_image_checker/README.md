# Wordans image checker

## Why this test exists

The product images on the Wordans Canada T-shirts listing page are not loading:

https://www.wordans.ca/blank-apparel-accessories-c37029/t-shirts-s2729

Product cards render, but the image area is blank (see `screenshots/broken-images.png`). This test reproduces the problem automatically so we can tell when it's fixed (or when it comes back).

![Broken product images](screenshots/broken-images.png)

The first run reproduced it: 54 of 55 large images were broken. See `reports/` for the write-up.

## What it checks

URLs are read from `urls.txt` (one per line, `#` for comments).

**Page URLs** are loaded in headless Chromium, scrolled to the bottom to trigger lazy loading, then checked for:

1. **Images exist:** at least one product image is rendered (otherwise the test would pass vacuously).
2. **On the network:** no product image request fails (4xx/5xx, DNS, blocked, aborted).
3. **No hangs:** no product image request is left without a response, with how long it waited.
4. **On the page:** no product `<img>` is left broken (`naturalWidth == 0`).

Site chrome (icons, badges, `.svg`, anything under `/assets/`) is reported separately and doesn't fail the test.

**Image URLs** (`.jpg`, `.png`, `.webp`, `.svg`, ...) are fetched directly with a browser-like User-Agent and a wordans.ca Referer, and checked for HTTP 200, an `image/*` content-type, a non-empty body and the time taken.

After the run, the test prints **one failing image URL** and offers to add it to `urls.txt`, so you can test that image on its own next time.

Reading the results together tells you where the problem is:

- Failed requests listed: the image CDN or URLs are the problem.
- Requests with no response: the CDN or network is hanging, not erroring.
- Broken images but no failed or pending requests: the page's lazy-load JS probably never swaps in the `src`.
- Direct image fetch passes but the page's copy is broken: look at the page itself (lazy-load code, referer rules).

## Run

You need Ruby (3.0+) and Node.js installed. Everything else is installed inside this folder.

```
./run.sh
```

It starts by listing what it will check (Ruby, Node, gems, Playwright, Chromium) and asks `Proceed? [y/N]`. Anything missing is installed inside this folder (Node 22 only if your system Node is older than 20). Delete the folder and it's all gone. Nothing is installed globally.

Options:

- `./run.sh --yes` skips the question (needed when not in a terminal)
- `./run.sh --setup` forces a reinstall of the Playwright driver and Chromium
- `./run.sh --with-deps` also installs Chromium's system libraries (uses sudo; the online workflow uses it)
- `HEADLESS=false ./run.sh` shows the browser (useful if the CDN blocks headless Chrome)
- `VERBOSE=1 ./run.sh` lists every failing image instead of the first five

## Running online (GitHub Actions)

This folder lives in the `alterisian.github.io` repo as `wordans_image_checker/` (served by Pages at https://alterisian.github.io/wordans_image_checker/). GitHub Pages only serves files and never runs the Ruby, so GitHub Actions does the running.

GitHub only reads workflows from the **root** of the repo, so the workflow is at `.github/workflows/wordans-image-checker.yml` (not in this folder) and is set to work inside `wordans_image_checker/`.

- **On demand:** repo > Actions tab > "Wordans image checker" > "Run workflow"
- **Daily:** 07:00 UTC, automatically
- **Results:** the end of the log is shown on the run's summary page, the full log is downloadable as the `test-log` artifact, and a failing test marks the run red (GitHub emails you)

It tests whatever is in `urls.txt`, so edit that file to change what it checks.

Notes:

- It runs from GitHub's servers, not your connection. If the image CDN treats datacenter IPs or regions differently, results can differ from what you see in your browser.
- On public repos, GitHub pauses scheduled runs after 60 days without repo activity. Re-enable it from the Actions tab.
- Pages publishes this folder's files publicly (README, screenshot, report, `urls.txt`). To keep them off the site, add `wordans_image_checker` to `exclude:` in `_config.yml`.

## Troubleshooting

- **Chromium won't start on Linux (missing libraries):** `sudo ./node_modules/.bin/playwright install-deps chromium`
- **Playwright version errors:** run `./run.sh --setup`; it re-matches the driver to the gem.

## Files

- `run.sh`: checks/installs the toolchain, then runs the test
- `urls.txt`: the URLs to test
- `wordans_images_test.rb`: the test
- `Gemfile`, `package.json`: dependencies
- `../.github/workflows/wordans-image-checker.yml` (repo root): runs the test on GitHub, daily and on demand
- `reports/`: write-ups of runs
- `screenshots/broken-images.png`: the page as it looked with images missing
