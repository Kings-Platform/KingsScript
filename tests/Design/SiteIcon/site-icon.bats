# Scripts/Design/SiteIcon/site-icon.sh (and find-icons.py): `kings site-icon <url>`. curl serves a fake
# web from a folder (the network is never reached), magick and rsvg-convert are stubs that record their
# arguments and write a file; find-icons.py and python3 are real, so the candidate order is tested for real.
#
# Scenario map:
#   usage        no URL -> exit 1, usage, curl not called
#   magick       missing -> exit 1 with the install hint, curl not called
#   --list       candidates best first (SVG, raster by size, ICO, /favicon.ico after the tab icons,
#                apple-touch-icon last); relative links resolved against the page; <base href> honored;
#                no icon links -> /favicon.ico only; --source replaces the discovery; a URL without a
#                scheme gets https://
#   download     first candidate that answers with an image wins; a 404 or an HTML page served with
#                200 is skipped; nothing usable -> exit 1; an unreadable page falls back to /favicon.ico
#   raster       largest frame, never upscaled, to <out>/<host>-icon.png; the path is the only stdout;
#                a small icon warns that the site has no larger one
#   svg          rendered by rsvg-convert at --size; without a browser engine falls back to magick
#   output       --name, --out and --size; KINGS_ICON_DIR as the default folder
#   conversion   magick producing nothing -> exit 1

load ../../helpers/common

# 1x1 PNG, and an SVG: real files, so `file` detects their kind.
PNG_B64="iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
SVG='<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><rect width="10" height="10"/></svg>'

setup() {
  common_setup
  export WEB="$BATS_TEST_TMPDIR/web"
  export OUT="$BATS_TEST_TMPDIR/out"
  export KINGS_CHROME="$BATS_TEST_TMPDIR/no-chrome"
  mkdir -p "$WEB" "$FAKE_LOG"
  install_stubs
}

# curl: a request with -w (the page) answers $WEB/page.html and prints the URL; any other request is an
# icon download (-o file) served from $WEB/<last path segment>, failing like `curl -f` when it's missing.
# magick: identify answers $WEB/dims (default 16x16) and the first frame; a conversion writes its last
# argument (the output), unless $WEB/magick-fails exists. rsvg-convert writes its -o argument.
install_stubs() {
  cat > "$FAKE_BIN/curl" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/curl.calls"
out=""; url=""; page=0
while [ \$# -gt 0 ]; do
  case "\$1" in
    -o) out="\$2"; shift ;;
    -w) page=1; shift ;;
    http*) url="\$1" ;;
  esac
  shift
done
if [ "\$page" = 1 ]; then
  [ -f "$WEB/page.html" ] && cp "$WEB/page.html" "\$out"
  printf '%s' "\${PAGE_URL_EFFECTIVE:-\$url}"
  exit 0
fi
[ -f "$WEB/\${url##*/}" ] || exit 22
cp "$WEB/\${url##*/}" "\$out"
STUB
  cat > "$FAKE_BIN/magick" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/magick.calls"
case "\$*" in
  *'%w %p'*) printf '16 0\n32 1\n' ;;
  *'%wx%h'*) cat "$WEB/dims" 2> /dev/null || printf '16x16' ;;
  *) [ -f "$WEB/magick-fails" ] || printf 'png' > "\${@: -1}" ;;
esac
STUB
  cat > "$FAKE_BIN/rsvg-convert" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >> "$FAKE_LOG/rsvg-convert.calls"
while [ \$# -gt 0 ]; do [ "\$1" = "-o" ] && printf 'png' > "\$2"; shift; done
STUB
  chmod +x "$FAKE_BIN/curl" "$FAKE_BIN/magick" "$FAKE_BIN/rsvg-convert"
}

# page <html>: the page the fake site serves.
page() {
  printf '%s\n' "$1" > "$WEB/page.html"
}

png() {
  printf '%s' "$PNG_B64" | base64 -d > "$WEB/$1"
}

svg() {
  printf '%s' "$SVG" > "$WEB/$1"
}

@test "site-icon without a URL exits 1 with usage" {
  # Given
  # When
  run -1 --separate-stderr kings site-icon
  # Then
  assert_output ""
  [[ "$stderr" == *"Usage: kings site-icon <url>"* ]] || false
  fake_assert_not_called curl
}

@test "site-icon without ImageMagick exits 1 with the install hint" {
  # Given
  rm "$FAKE_BIN/magick"
  path_without magick
  # When
  run -1 --separate-stderr kings site-icon example.com
  # Then
  [[ "$stderr" == *"ImageMagick (magick) is required: brew install imagemagick"* ]] || false
  fake_assert_not_called curl
}

@test "site-icon --list prints the candidates best first" {
  # Given a page with every kind of icon, in the worst order
  page '<html><head>
    <link rel="apple-touch-icon" href="/touch.png">
    <link rel="icon" type="image/x-icon" href="/old.ico">
    <link rel="icon" sizes="32x32" href="/small.png">
    <link rel="shortcut icon" sizes="96x96" href="/big.png">
    <link rel="icon" type="image/svg+xml" href="/logo.svg">
    <link rel="stylesheet" href="/style.css">
  </head></html>'
  # When
  run kings site-icon https://example.com/home --list
  # Then
  assert_success
  assert_output "https://example.com/logo.svg
https://example.com/big.png
https://example.com/small.png
https://example.com/old.ico
https://example.com/favicon.ico
https://example.com/touch.png"
}

@test "site-icon --list resolves relative links against the base href" {
  # Given
  page '<html><head><base href="https://cdn.example.net/assets/"><link rel="icon" href="icon.png"></head></html>'
  # When
  run kings site-icon https://example.com --list
  # Then
  assert_success
  assert_line --index 0 "https://cdn.example.net/assets/icon.png"
}

@test "site-icon --list without icon links offers /favicon.ico only" {
  # Given
  page '<html><head><title>x</title></head></html>'
  # When
  run kings site-icon example.com/some/page --list
  # Then
  assert_success
  assert_output "https://example.com/favicon.ico"
}

@test "site-icon --list --source prints only that source" {
  # Given
  page '<html><head><link rel="icon" href="/a.png"></head></html>'
  # When
  run kings site-icon example.com --list --source https://other.test/logo.png
  # Then
  assert_success
  assert_output "https://other.test/logo.png"
}

@test "site-icon adds https:// to a URL without a scheme" {
  # Given
  # When
  run kings site-icon example.com --list
  # Then
  assert_success
  [[ "$(head -1 "$FAKE_LOG/curl.calls")" == *" https://example.com" ]] || false
}

@test "site-icon saves the best icon as a PNG named after the site and prints only its path" {
  # Given
  page '<html><head><link rel="icon" href="/big.png"></head></html>'
  png big.png
  printf '256x256' > "$WEB/dims"
  # When
  run --separate-stderr kings site-icon https://www.example.com --out "$OUT"
  # Then
  assert_success
  assert_output "$OUT/example-icon.png"
  assert_file_exists "$OUT/example-icon.png"
  [[ "$stderr" == *"Source: https://www.example.com/big.png (png)"* ]] || false
  [[ "$stderr" == *"Saved 256x256 PNG"* ]] || false
  [[ "$stderr" != *"Only"* ]] || false
}

@test "site-icon takes the largest frame of the icon and never upscales it" {
  # Given an icon whose frames are 16 and 32 pixels wide (the stub lists frame 1 as the largest)
  page '<html><head><link rel="icon" href="/big.png"></head></html>'
  png big.png
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT" --size 128
  # Then
  assert_success
  grep -qE "^[^ ]+/icon\\.1\\.png\\[1\\] -background none -resize 128x128> $OUT/example-icon.png$" "$FAKE_LOG/magick.calls"
}

@test "site-icon warns when the site has no icon larger than 128 pixels" {
  # Given
  page '<html><head><link rel="icon" href="/big.png"></head></html>'
  png big.png
  printf '32x32' > "$WEB/dims"
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_success
  [[ "$stderr" == *"WARN: Only 32x32 available: the site publishes no larger icon"* ]] || false
}

@test "site-icon skips a candidate that is missing and one that is not an image" {
  # Given the first icon is a 404, the second an HTML page served with 200, the third a PNG
  page '<html><head>
    <link rel="icon" sizes="96x96" href="/gone.png">
    <link rel="icon" sizes="64x64" href="/error.png">
    <link rel="icon" sizes="32x32" href="/real.png">
  </head></html>'
  printf '<html><body>Not found</body></html>' > "$WEB/error.png"
  png real.png
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_success
  [[ "$stderr" == *"Source: https://example.com/real.png (png)"* ]] || false
}

@test "site-icon exits 1 when no candidate is an image" {
  # Given
  page '<html><head><link rel="icon" href="/error.png"></head></html>'
  printf '<html><body>Not found</body></html>' > "$WEB/error.png"
  # When
  run -1 --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_output ""
  [[ "$stderr" == *"No icon found for https://example.com"* ]] || false
  assert_not_exist "$OUT/example-icon.png"
}

@test "site-icon falls back to /favicon.ico when the page can't be read" {
  # Given no page at all, and an icon at /favicon.ico
  png favicon.ico
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_success
  [[ "$stderr" == *"WARN: Couldn't read the page; trying /favicon.ico only"* ]] || false
  [[ "$stderr" == *"Source: https://example.com/favicon.ico (png)"* ]] || false
}

@test "site-icon names the file after the host that answered after redirects" {
  # Given example.com redirects to www.final.org
  page '<html><head><link rel="icon" href="/big.png"></head></html>'
  png big.png
  export PAGE_URL_EFFECTIVE="https://www.final.org/home"
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_success
  assert_output "$OUT/final-icon.png"
}

@test "site-icon --name, --out and KINGS_ICON_DIR decide where the file goes" {
  # Given
  page '<html><head><link rel="icon" href="/big.png"></head></html>'
  png big.png
  # When --name with --out
  run --separate-stderr kings site-icon example.com --out "$OUT/nested" --name logo.png
  # Then
  assert_success
  assert_output "$OUT/nested/logo.png"
  # When only KINGS_ICON_DIR
  KINGS_ICON_DIR="$OUT/default" run --separate-stderr kings site-icon example.com
  # Then
  assert_output "$OUT/default/example-icon.png"
}

@test "site-icon renders an SVG with rsvg-convert at the requested size" {
  # Given
  page '<html><head><link rel="icon" type="image/svg+xml" href="/logo.svg"></head></html>'
  svg logo.svg
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT" --size 64
  # Then
  assert_success
  assert_output "$OUT/example-icon.png"
  [[ "$stderr" == *"Source: https://example.com/logo.svg (svg)"* ]] || false
  grep -qE "^-w 64 -h 64 --keep-aspect-ratio [^ ]+/icon\\.1\\.svg -o $OUT/example-icon.png$" "$FAKE_LOG/rsvg-convert.calls"
}

@test "site-icon renders an SVG with ImageMagick, and warns, when there is no rsvg-convert or Chrome" {
  # Given
  rm "$FAKE_BIN/rsvg-convert"
  path_without rsvg-convert
  page '<html><head><link rel="icon" type="image/svg+xml" href="/logo.svg"></head></html>'
  svg logo.svg
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_success
  [[ "$stderr" == *"WARN: No rsvg-convert or Chrome: rendering with ImageMagick"* ]] || false
  grep -qE "^-background none -density 1024 [^ ]+/icon\\.1\\.svg -resize 512x512 $OUT/example-icon.png$" "$FAKE_LOG/magick.calls"
}

@test "site-icon exits 1 when the conversion produces nothing" {
  # Given
  page '<html><head><link rel="icon" href="/big.png"></head></html>'
  png big.png
  touch "$WEB/magick-fails"
  # When
  run -1 --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_output ""
  [[ "$stderr" == *"Conversion failed for https://example.com/big.png"* ]] || false
}

@test "site-icon accepts an icon given as a data: URI" {
  # Given a page whose only icon is embedded as an SVG data URI
  page '<html><head><link rel="icon" type="image/svg+xml" href="data:image/svg+xml;utf8,<svg xmlns=%22http://www.w3.org/2000/svg%22 width=%2210%22 height=%2210%22><rect width=%2210%22 height=%2210%22/></svg>"></head></html>'
  # When
  run --separate-stderr kings site-icon example.com --out "$OUT"
  # Then
  assert_success
  [[ "$stderr" == *"(svg)"* ]] || false
  assert_file_exists "$OUT/example-icon.png"
}
