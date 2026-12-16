terraform {
  # plantimestamp() and timecmp() need 1.5+; S3 native locking needs 1.10+.
  required_version = ">= 1.10"
}
