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

variable "repositories" {
  description = "Forgejo repos to create."
  type = map(object({
    private   = bool
    auto_init = bool
  }))
}