variable "forgejo_host" {
  type = string
}

variable "forgejo_api_token" {
  type      = string
  sensitive = true
}

variable "repository_owner" {
  type    = string
  default = "terraform"
}

variable "push_mirrors" {
  description = "Push mirrors keyed by source repository name."
  type = map(object({
    remote_address  = string
    remote_username = string
    remote_password = string
    branch_filter   = string
    interval        = string
    sync_on_commit  = bool
  }))
}
