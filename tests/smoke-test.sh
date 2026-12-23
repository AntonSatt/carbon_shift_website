#!/usr/bin/env bash
# Starts both images together and checks that the site works, with nothing but
# Docker, curl and jq: tests/smoke-test.sh BACKEND_IMAGE FRONTEND_IMAGE
# No keys are used, and the browser can only reach the two images.
set -euo pipefail
backend=${1:?usage: smoke-test.sh BACKEND_IMAGE FRONTEND_IMAGE}
frontend=${2:?usage: smoke-test.sh BACKEND_IMAGE FRONTEND_IMAGE}
browser=chromedp/headless-shell:160.0.8195.19@sha256:d37e2e4618c3c2616e71c17a22df2689c5c22ce526972fb759b60d009251832b
tests=$(dirname "$0")
name=carbonshift-smoke-$$
trap 'docker rm -f "$name-browser" "$name-frontend" "$name" >/dev/null 2>&1' EXIT
fail() {
  echo "FAIL: $*" >&2
  for part in "$name" "$name-frontend"; do docker logs --tail 50 "$part" >&2 || true; done
  exit 1
}

# All three share one network, so they find each other on localhost.
docker run -d --name "$name" -p 127.0.0.1::8000 -p 127.0.0.1::3000 "$backend" >/dev/null
docker run -d --name "$name-frontend" --network "container:$name" "$frontend" >/dev/null
docker run -d --name "$name-browser" --network "container:$name" \
  --entrypoint /headless-shell/headless-shell "$browser" --no-sandbox --disable-gpu \
  --remote-debugging-port=9222 --host-resolver-rules="MAP * ~NOTFOUND, EXCLUDE localhost" >/dev/null
api=http://$(docker port "$name" 8000)/api/v1
site=http://$(docker port "$name" 3000)
for _ in $(seq 60); do
  curl -fs "$api/health" >/dev/null && curl -fs "$site" >/dev/null && break
  sleep 0.5
done

curl -fsS "$api/health" | jq -e '.status == "healthy"' >/dev/null || fail "the API is not healthy"
curl -fsS "$site" | grep -qF "Calculate Carbon Impact" || fail "the front page has no form"
curl -fsS "$site/about" | grep -qF "CarbonShift" || fail "the about page does not answer"

simulate() { curl -sS "$api/simulate" -H 'Content-Type: application/json' -d "$1" "${@:2}"; }
simulate '{"instance_type":"m5.large","current_region":"eu-central-1"}' | jq -e '
  .success and .ai_provider == "template" and (.ai_insights | length > 100)
  and .request.hours_per_month == 730
  and .current_region_result.carbon_emissions_kg == 8.01
  and .current_region_result.monthly_cost_usd == 77.09
  and .best_carbon_region.region_code == "ca-central-1"
  and (.comparison_regions | length > 10)' >/dev/null || fail "the simulation gives the wrong answer"
[ "$(simulate '{"instance_type":"m5.large"}' -o /dev/null -w '%{http_code}')" = 422 ] || fail "a request without a region is not refused"

docker run --rm -i --network none --entrypoint python "$backend" - <"$tests/outside-services.py" ||
  fail "AWS or OpenRouter is not called the way it should be"
docker run --rm -i --network "container:$name" --entrypoint node "$frontend" --input-type=module - <"$tests/browser.mjs" ||
  fail "the site does not work in a browser"

for image in "$backend" "$frontend"; do
  [ "$(docker run --rm --entrypoint id "$image" -u)" != 0 ] || fail "$image runs as root"
done
echo "The site works"
