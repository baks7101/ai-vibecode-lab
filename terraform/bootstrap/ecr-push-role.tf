# =============================================================================
# CI IMAGE PUSH ROLE: the ONLY identity that can put images into ECR
# -----------------------------------------------------------------------------
# Separate from github_actions (main.tf) on purpose: that role is trusted by
# pull requests. If push lived there, any PR, including one from a
# compromised branch, could publish an image. This role trusts ONLY pushes
# to main, i.e. code that passed review and the full pipeline.
#
# The push runs inside SecureStack-platform's reusable workflow, but GitHub
# sets the OIDC sub claim from the CALLING repo and ref, so the sub below
# is correct.
#
# Permissions: push to the three repos in ecr.tf and read image details. No
# delete actions: if misused it can add images but cannot destroy history.
# ecr:GetAuthorizationToken must be on "*" (AWS does not scope it to a repo);
# it only issues a registry login, and the repo-scoped actions below still
# decide what that login can do.
#
# Possible hardening (logged): a GitHub Environment with deployment-branch
# rules and required reviewers; sub would become
# repo:baks7101/ai-vibecode-lab:environment:<name>.
# =============================================================================

data "aws_iam_policy_document" "github_actions_image_push_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    effect  = "Allow"

    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    # Pushes to main ONLY. No pull_request entry: PRs build and scan images
    # but can never publish them.
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:baks7101/ai-vibecode-lab:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "github_actions_image_push" {
  name               = "github-actions-ai-vibecode-lab-image-push"
  assume_role_policy = data.aws_iam_policy_document.github_actions_image_push_assume.json

  tags = {
    Name = "github-actions-ai-vibecode-lab-image-push"
  }
}

resource "aws_iam_role_policy" "github_actions_image_push" {
  name = "ecr-push-only"
  role = aws_iam_role.github_actions_image_push.id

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
        Sid    = "PushToOurReposOnly"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
          "ecr:BatchGetImage",
          "ecr:DescribeImages",
        ]
        Resource = [for repo in aws_ecr_repository.this : repo.arn]
      },
    ]
  })
}

output "github_actions_image_push_role_arn" {
  description = "ARN of the role the pipeline assumes to push images (main only)"
  value       = aws_iam_role.github_actions_image_push.arn
}
