#!/bin/bash
# Cleanup script for Lab 03

set -e

if [[ $EUID -ne 0 ]]; then
   echo "❌ This script must be run as root (use sudo)"
   exit 1
fi

echo "Cleaning up Lab 03..."

# Delete namespaces (this automatically removes veth pairs)
ip netns del ns-red 2>/dev/null || true
ip netns del ns-green 2>/dev/null || true
ip netns del ns-router 2>/dev/null || true

echo "🎀༘⋆ Cleanup complete!"
