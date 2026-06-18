output "function_name" {
  description = "Lambda function name (the boots pipeline targets this with update-function-code)."
  value       = aws_lambda_function.boots.function_name
}

output "function_arn" {
  value = aws_lambda_function.boots.arn
}

output "exec_role_arn" {
  value = aws_iam_role.exec.arn
}
