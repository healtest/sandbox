#!/usr/bin/env bash
set -euo pipefail

# Defining the network targets
TARGETS=("10.10.10.11" "10.10.10.12" "10.10.10.13" "10.10.10.254")

echo "Starting the baseline telemetry monitor..."
echo "Press [CTRL+C] to stop."
echo "-------------------------------------------------"

while true; do
    for IP in "${TARGETS[@]}"; do
        # Ping 1 time, timeout after 1 second
        RESULT=$(ping -c 1 -W 1 "$IP" 2>&1 || true)

        # Checking if ping failed
        if [[ "$RESULT" == *"100% packet loss"* ]] || [[ "$RESULT" == *"100.0% packet loss"* ]] || [[ "$RESULT" == *"errors"* ]] || [[ "$RESULT" != *"time="* ]]; then
            echo "$(date +'%H:%M:%S') | $IP | STATUS: DROP / TIMEOUT"
        else
            # Extracting the latency in ms (POSIX sed for Linux & macOS portability)
            LATENCY=$(printf '%s\n' "$RESULT" | sed -n 's/.*time=\([0-9.]*\).*/\1/p' | head -n1)
            echo "$(date +'%H:%M:%S') | $IP | STATUS: UP | LATENCY: ${LATENCY:-N/A}ms"
        fi
    done
    echo "-------------------------------------------------"
    sleep 2
done
