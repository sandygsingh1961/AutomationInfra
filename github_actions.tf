# GitHub Actions -> AWS via OIDC (no stored keys).
# The role can ONLY open/close inbound rules on the web security group, so a runner can
# whitelist its own IP for the duration of a deploy.

variable "github_repo" {
  type        = string
  default     = "sandygsingh1961/AutomationInfra"
  description = "owner/repo allowed to assume the deploy role"
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role" "github_deploy" {
  name = "${var.name}-github-deploy"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = { "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com" }
        StringLike = { "token.actions.githubusercontent.com:sub" = [
          "repo:${var.github_repo}:*",
          "repo:sandygsingh1961@156407526/AutomationInfra@*:*",
          "repo:sandygsingh1961/SpencesAPI:environment:production",
          "repo:sandygsingh1961@156407526/SpencesAPI@1495521151:environment:production",
        ] }
      }
    }]
  })
}

data "aws_caller_identity" "current" {}

resource "aws_iam_role_policy" "github_sg_ssh" {
  name = "open-close-ssh-on-web-sg"
  role = aws_iam_role.github_deploy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ec2:AuthorizeSecurityGroupIngress", "ec2:RevokeSecurityGroupIngress"]
      Resource = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:security-group/${module.network.web_sg_id}"
    }]
  })
}

output "github_deploy_role_arn" { value = aws_iam_role.github_deploy.arn }
output "web_sg_id" { value = module.network.web_sg_id }
