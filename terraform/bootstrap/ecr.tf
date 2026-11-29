# =============================================================================
# CONTAINER REGISTRY (ECR): persistent, like the CI identity in main.tf
# -----------------------------------------------------------------------------
# Moved here from modules/security (29 Nov). In the main stack the repos were
# destroyed with the cluster, taking every image with them, so CI could only
# push while a cluster existed, and digests pinned in Git pointed at nothing
# after teardown. The registry is long-lived; the cluster is not.
#
# Changed from the old definitions, on purpose:
# - encryption: AWS-managed ECR KMS key instead of the main stack's key (that
#   key is destroyed on teardown, which would make images unreadable).
#   Trade-off: no custom key policy; acceptable in a single account.
# - force_delete = false: deleting a repo that still holds images must be a
#   deliberate act, not a side effect of terraform destroy.
# - per-repo image counts: the guard image is ~2-3 GB compressed, keep 5.
#
# Known risk (logged): "keep last N" can expire the digest the Deployment is
# pinned to if enough newer images are pushed. Fix later with a tag rule that
# protects released images.
# =============================================================================

locals {
  ecr_repositories = {
    "securestack-api"       = { keep_images = 10 }
    "securestack-frontend"  = { keep_images = 10 }
    "securestack-llm-guard" = { keep_images = 5 }
  }
}

resource "aws_ecr_repository" "this" {
  for_each = local.ecr_repositories

  name                 = each.key
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "KMS"
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = local.ecr_repositories
  repository = aws_ecr_repository.this[each.key].name

  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep only the last ${each.value.keep_images} images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = each.value.keep_images
      }
      action = { type = "expire" }
    }]
  })
}

output "ecr_repository_urls" {
  description = "ECR repository URL per image"
  value       = { for name, repo in aws_ecr_repository.this : name => repo.repository_url }
}
