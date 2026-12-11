#!/bin/sh
set -eu

mkdir -p dist
cp index.html config.js dist/
cat > dist/404.html <<'HTML'
<!doctype html>
<html lang="zh-Hant">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>找不到頁面｜MysteryTrip</title>
</head>
<body>
  <h1>找不到頁面</h1>
  <p><a href="/">返回 MysteryTrip</a></p>
</body>
</html>
HTML
