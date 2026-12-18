#!/bin/sh
# QA fake scene child (DEBUG builds only): reads the prompt on stdin, prints the stored reference review scene.
cat >/dev/null
exec cat "$(dirname "$0")/../../Tests/StudioCoreTests/Fixtures/Scenes/reference/review.json"
