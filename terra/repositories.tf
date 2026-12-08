resource "forgejo_repository" "managed" {
  provider = forgejo.primary

  for_each = var.repositories

  owner     = var.repository_owner
  name      = each.key
  private   = each.value.private
  auto_init = each.value.auto_init
}

output "repositories" {
  description = "Repos URLs"
  value = {
    for name, repository in forgejo_repository.managed : name => {
      html_url  = repository.html_url
      clone_url = repository.clone_url
      ssh_url   = repository.ssh_url
    }
  }
}
