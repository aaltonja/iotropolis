locals {
  password_file_content = join("\n", [
    for user in var.mosquitto_user_grants : "${user.username}:${user.password}"
  ])
  acl_entries = flatten([
    for user in var.mosquitto_user_grants : [
      for grant in user.grants : <<-EOT
        user ${user.username}
        topic ${grant.type} ${grant.topic}
      EOT
    ]
  ])
  acl_file_content = join("\n", concat(
    local.acl_entries,
    [
      "",
      "# Deny everything else by default",
      "pattern write",
      "pattern read",
      ""
    ]
  ))
}