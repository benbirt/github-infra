# One-off import that adopts cv into state on the first apply. Delete this
# file after that apply succeeds.

import {
  to = github_repository.this["cv"]
  id = "cv"
}
