#!/bin/bash
# Cleanup script for Lab 01
#
# Deleting a namespace automatically deletes all interfaces inside it,
# so we only need to delete the namespaces themselves.

set -e

if [[ $EUID -ne 0 ]]; then
   echo "❌ This script must be run as root (use sudo)"
   exit 1
fi

echo "Cleaning up Lab 01..."

# Delete the namespaces
# The 2>/dev/null redirects errors if namespace doesn't exist
# The || true prevents the script from exiting if the command fails
ip netns del ns-red 2>/dev/null || true
ip netns del ns-blue 2>/dev/null || true

echo "Cleanup complete!"
