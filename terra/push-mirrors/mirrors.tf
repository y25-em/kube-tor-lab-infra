resource "forgejo_push_mirror" "managed" {
  provider = forgejo.mirror

  for_each = var.push_mirrors

  owner           = var.repository_owner
  repository      = each.key
  remote_address  = each.value.remote_address
  remote_username = each.value.remote_username
  remote_password = each.value.remote_password
  branch_filter   = each.value.branch_filter
  interval        = each.value.interval
  sync_on_commit  = each.value.sync_on_commit
}

output "push_mirrors" {
  description = "Status of the configured Forgejo push mirrors."
  sensitive   = true
  value = {
    for name, mirror in forgejo_push_mirror.managed : name => {
      id          = mirror.id
      remote_name = mirror.remote_name
      created     = mirror.created
      last_update = mirror.last_update
      last_error  = mirror.last_error
    }
  }
}
