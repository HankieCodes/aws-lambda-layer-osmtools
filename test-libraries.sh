#!/bin/bash
set -e

# Script to test the built Lambda layers against the real Lambda Node runtimes.
# Usage: ./test-libraries.sh

# Check if zip files exist
for layer in base osrm tilemaker osmium; do
    if [[ ! -f "build/aws-lambda-layer-osmtools-$layer.zip" ]]; then
        echo "Error: aws-lambda-layer-osmtools-$layer.zip not found. Please run ./build-libraries.sh first."
        exit 1
    fi
done

echo "Extracting layers..."
LAYERS_DIR="$(mktemp -d)"
trap 'rm -rf "$LAYERS_DIR"' EXIT
for layer in base osrm tilemaker osmium; do
    unzip -q "build/aws-lambda-layer-osmtools-$layer.zip" -d "$LAYERS_DIR"
done

for node_version in 24 26; do
    image="public.ecr.aws/lambda/nodejs:${node_version}"
    echo "Testing layers on ${image}..."
    docker run --rm \
        --platform linux/amd64 \
        --entrypoint /bin/bash \
        -v "$LAYERS_DIR:/opt:ro" \
        "$image" -lc '
            set -e
            W=/opt/bin/osmtools-exec-wrapper
            echo -n "osrm-extract: "; "$W" /opt/bin/osrm-extract --version
            echo -n "osmium:       "; "$W" /opt/bin/osmium --version | head -n1
            echo -n "tilemaker:    "; "$W" /opt/bin/tilemaker --help 2>&1 | head -n1
            # OSRM 26.x is ESM-only; import it directly by absolute path.
            echo -n "node binding: "; "$W" /var/lang/bin/node --input-type=module -e '\''
                import OSRM from "file:///opt/nodejs/node_modules/@project-osrm/osrm/lib/index.js";
                console.log(process.version, OSRM.version);
            '\''
        '
done

echo "Tests completed successfully."
