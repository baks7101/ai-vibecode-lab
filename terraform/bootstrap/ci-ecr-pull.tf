# =============================================================================
# CI READ-ONLY PULL of the guard image (for DAST on pull requests)
# -----------------------------------------------------------------------------
# The DAST stage runs the app next to the SAME guard image we deploy, on
# pull requests. That image is in private ECR, and this role (assumed by PRs
# and by pushes to main, see main.tf) could not even log in to ECR.
#
# Separate from terraform-plan-minimal on purpose: that policy holds exactly
# what the OPA plan step needs, and its comment says so.
#
# Read-only and one repo only: pulling cannot change or delete anything,
# and the api/frontend repos stay out of reach. Pushing remains possible
# only via github-actions-ai-vibecode-lab-image-push (main only).
# =============================================================================

resource "aws_iam_role_policy" "github_actions_ecr_pull_guard" {
  name = "ecr-pull-guard-only"
  role = aws_iam_role.github_actions.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "RegistryLogin"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        Sid    = "PullGuardImageOnly"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
        ]
        Resource = [aws_ecr_repository.this["securestack-llm-guard"].arn]
      },
    ]
  })
}
