# Web UI Vendor Assets

The Web UI ships with local copies of every third-party asset it uses, so the
camera works with no uplink and no external asset requests.

- `files/www/a/vendor-lite/` is the reduced set installed on every camera,
  flattened directly into `/a/`. It is built by
  `scripts/optimize-offline-vendor.sh` from the full copies in
  `files/www/a/vendor/` and the icon optimizer output.
- `files/www/a/vendor/` holds the full upstream copies for development only;
  it is not installed into the firmware image.
- `scripts/apply_local_assets.py` rewrites the CDN asset tags in every
  installed HTML page to the local `/a/` paths during the build.

## Shipped files

```
vendor-lite/
├── bootstrap.min.css          # PurgeCSS-trimmed Bootstrap CSS
├── bootstrap.bundle.min.js    # Tree-shaken Bootstrap JS bundle
├── bootstrap-icons.min.css    # Bootstrap Icons CSS subset
├── chart.umd.min.js           # Chart.js
├── montserrat.css             # @font-face CSS for Montserrat
├── bootstrap-icons.woff2      # Bootstrap Icons webfont subset
└── montserrat-latin.woff2     # Montserrat variable font (latin)
```

`montserrat.css` and `bootstrap-icons.min.css` must reference their font files
by bare filename (`url('montserrat-latin.woff2')`) because the shipped bundle
is flat under `/a/`.

## Regenerating

Run `scripts/optimize-offline-vendor.sh` after changing any vendor asset or
adding new UI classes. The script scans every package web root so the trimmed
Bootstrap CSS and icon subset cover streamer and plugin pages too.

Notes:

- Files in `vendor-lite/` are installed flat into `/var/www/a/` on the device.
- This README is **not** installed to the firmware image.
