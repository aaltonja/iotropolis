terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }

  backend "s3" {
    bucket       = "iotropolis-terraform-state"
    key          = "backups/terraform.tfstate"
    region       = "eu-north-1"
    profile      = "iotropolis"
    use_lockfile = true
  }
}

provider "aws" {
  region  = "eu-north-1"
  profile = "iotropolis"
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "restic" {
  bucket        = "iotropolis-restic-${data.aws_caller_identity.current.account_id}-eu-north-1"
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "restic" {
  bucket                  = aws_s3_bucket.restic.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "restic" {
  bucket = aws_s3_bucket.restic.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "restic" {
  bucket = aws_s3_bucket.restic.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_policy" "restic" {
  bucket = aws_s3_bucket.restic.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "RequireTLS"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.restic.arn, "${aws_s3_bucket.restic.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })
}

resource "aws_s3_bucket_lifecycle_configuration" "restic" {
  bucket = aws_s3_bucket.restic.id
  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_iam_user" "restic" {
  name = "iotropolis-restic"
}

resource "aws_iam_user_policy" "restic" {
  name = "iotropolis-restic"
  user = aws_iam_user.restic.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetBucketLocation", "s3:ListBucketMultipartUploads"]
        Resource = aws_s3_bucket.restic.arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload", "s3:ListMultipartUploadParts"]
        Resource = "${aws_s3_bucket.restic.arn}/repository/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "${aws_s3_bucket.restic.arn}/monitoring/backup-success"
      }
    ]
  })
}

resource "aws_iam_access_key" "restic" {
  user = aws_iam_user.restic.name
}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

resource "aws_iam_role" "freshness" {
  name = "iotropolis-backup-freshness"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Principal = {
        Federated = data.aws_iam_openid_connect_provider.github.arn
      }
      Action = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = "repo:aaltonja/iotropolis:ref:refs/heads/main"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "freshness" {
  name = "heartbeat-only"
  role = aws_iam_role.freshness.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject"]
      Resource = "${aws_s3_bucket.restic.arn}/monitoring/backup-success"
    }]
  })
}
