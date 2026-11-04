mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }
}

override_resource {
  target          = aws_s3_bucket.restic
  override_during = plan
  values = {
    arn = "arn:aws:s3:::iotropolis-restic-test"
    id  = "iotropolis-restic-test"
  }
}

run "private_nonexpiring_repository" {
  command = plan

  assert {
    condition = (
      aws_s3_bucket_public_access_block.restic.block_public_acls &&
      aws_s3_bucket_public_access_block.restic.block_public_policy &&
      aws_s3_bucket_public_access_block.restic.ignore_public_acls &&
      aws_s3_bucket_public_access_block.restic.restrict_public_buckets
    )
    error_message = "All public-access protections must remain enabled."
  }

  assert {
    condition     = aws_s3_bucket.restic.force_destroy == false
    error_message = "Destroy must never remove nonempty backup storage."
  }

  assert {
    condition = alltrue([
      for r in aws_s3_bucket_lifecycle_configuration.restic.rule :
      length(r.expiration) == 0 && length(r.transition) == 0 &&
      length(r.noncurrent_version_expiration) == 0 &&
      length(r.noncurrent_version_transition) == 0
    ])
    error_message = "S3 lifecycle must not expire or archive Restic chunks."
  }

  assert {
    condition     = jsondecode(aws_iam_user_policy.restic.policy).Statement[1].Resource == "${aws_s3_bucket.restic.arn}/repository/*"
    error_message = "Backup object permissions must stay in the dedicated repository prefix."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.restic.policy).Statement[0].Condition.Bool["aws:SecureTransport"] == "false"
    error_message = "The bucket policy must reject unencrypted HTTP."
  }
}
