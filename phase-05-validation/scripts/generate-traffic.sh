#!/usr/bin/env bash
# generate-traffic.sh
# Drives HTTP traffic against PetClinic to produce traces in Splunk APM.
# Run this while port-forward is active:
#   kubectl port-forward svc/petclinic 8080:80 -n apps
#
# Usage:
#   ./phase-05-validation/scripts/generate-traffic.sh [iterations] [base_url]
#
# Defaults: 30 iterations against http://localhost:8080

set -euo pipefail

ITERATIONS=${1:-30}
BASE_URL=${2:-"http://localhost:8080"}

ENDPOINTS=(
  "/owners"
  "/owners?lastName="
  "/owners/1"
  "/vets.html"
  "/oups"          # Triggers a 500 error span — useful for error rate validation
)

echo "Sending ${ITERATIONS} rounds of traffic to ${BASE_URL} ..."
echo "Press Ctrl+C to stop early."
echo ""

for i in $(seq 1 "$ITERATIONS"); do
  for endpoint in "${ENDPOINTS[@]}"; do
    status=$(curl -s -o /dev/null -w "%{http_code}" "${BASE_URL}${endpoint}" || echo "000")
    printf "  [%02d] %-30s → %s\n" "$i" "$endpoint" "$status"
  done
  sleep 1
done

echo ""
echo "Done. Check Splunk APM in ~60 seconds for traces."
