# What comes with Jumpstart's paid plans says so instead of doing nothing.

run "siem_needs_a_paid_plan" {
  command = plan
  variables {
    config_file = "tests/fixtures/paid-siem.yaml"
  }
  expect_failures = [output.logs]
}
