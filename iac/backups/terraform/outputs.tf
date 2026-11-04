output "repository" {
  value = "s3:s3.eu-north-1.amazonaws.com/${aws_s3_bucket.restic.id}/repository"
}

output "access_key_id" {
  value     = aws_iam_access_key.restic.id
  sensitive = true
}

output "secret_access_key" {
  value     = aws_iam_access_key.restic.secret
  sensitive = true
}
