#!/bin/bash
# deploy.sh - Unified deployment utility
set -euo pipefail

error_exit() { echo "ERROR: $1" >&2; exit 1; }

# Help message
show_help() {
    cat << EOF
Usage: ./deploy.sh [OPTIONS]

Unified deployment utility for building and pushing pipeline container images.

Options:
  --profile [name]     Select deployment profile from deploy-to.json (default: "default")
  --build              Build the Docker image
  --push               Push the image to ECR
  --purge-docker       Clean up Docker build cache
  -h, --help           Show this help message and exit

Example:
  ./deploy.sh --profile default --build --push
EOF
    exit 0
}

DEPLOY_JSON="deploy-to.json"

# Default state
BUILD_ENABLED=false
PUSH_ENABLED=false
PURGE_ENABLED=false
PROFILE="default"

# Parse Args
while [[ "$#" -gt 0 ]]; do
    case $1 in
        --profile) PROFILE="$2"; shift ;;
        --build) BUILD_ENABLED=true ;;
        --push) PUSH_ENABLED=true ;;
        --purge-docker) PURGE_ENABLED=true ;;
        -h|--help) show_help ;;
        *) 
            echo "Unknown argument: $1"
            show_help ;;
    esac
    shift
done

# Pre-flight checks
command -v docker >/dev/null 2>&1 || error_exit "Docker is not installed."
command -v aws >/dev/null 2>&1 || error_exit "AWS CLI is not installed."
[[ -f "$DEPLOY_JSON" ]] || error_exit "$DEPLOY_JSON not found."

if ! python3 -c "import json; exit(0 if '$PROFILE' in json.load(open('$DEPLOY_JSON')) else 1)"; then
    error_exit "Profile '$PROFILE' not found in $DEPLOY_JSON."
fi

ECR_REPO=$(python3 -c "import json; print(json.load(open('$DEPLOY_JSON'))['$PROFILE']['ecr_repository'])")
REGIONS=$(python3 -c "import json; print(' '.join(json.load(open('$DEPLOY_JSON'))['$PROFILE']['aws_regions']))")

# Generate timestamp in YYYY.MM.DD.hh.mm,ss format
TIMESTAMP_TAG=$(date +"%Y.%m.%d.%H.%M.%S")
BASE_IMAGE_TAG="latest"

if [[ "$PURGE_ENABLED" == true ]]; then
    echo "Purging build cache..."
    docker builder prune -a -f || error_exit "Failed to purge docker cache."
fi

# Build (tag with both latest and timestamp)
if [[ "$BUILD_ENABLED" == true ]]; then
    echo "Building image..."
    docker build -t "${ECR_REPO}:${BASE_IMAGE_TAG}" -t "${ECR_REPO}:${TIMESTAMP_TAG}" . || error_exit "Build failed."
fi

# Push
if [[ "$PUSH_ENABLED" == true ]]; then
    for region in $REGIONS; do
        # Fetch URI and validate it is not empty
        REGISTRY_URI=$(aws ecr describe-repositories --repository-names "$ECR_REPO" --region "$region" --query 'repositories[0].repositoryUri' --output text 2>/dev/null 2>&1 || echo "")
        
        if [[ -z "$REGISTRY_URI" ]]; then
            error_exit "Could not resolve ECR repository URI for region $region."
        fi

        # Perform login
        echo "Logging into $REGISTRY_URI..."
        aws ecr get-login-password --region "$region" | docker login --username AWS --password-stdin "$REGISTRY_URI"

        # Tag and push both 'latest' and the timestamp tag
        docker tag "${ECR_REPO}:${BASE_IMAGE_TAG}" "${REGISTRY_URI}:${BASE_IMAGE_TAG}"
        docker push "${REGISTRY_URI}:${BASE_IMAGE_TAG}"

        docker tag "${ECR_REPO}:${TIMESTAMP_TAG}" "${REGISTRY_URI}:${TIMESTAMP_TAG}"
        docker push "${REGISTRY_URI}:${TIMESTAMP_TAG}"
    done
fi
