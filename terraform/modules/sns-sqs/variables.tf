variable "env" {
  description = "Environment name (staging | prod)."
  type        = string
}

# Each consumer queue: name + whether it is SNS-subscribed to the domain-events
# topic, plus its redrive maxReceiveCount.
#
# - boots-notifications : NOT SNS-subscribed (dora sends directly). subscribe=false
#
# The procal-domain-events SNS topic currently has no subscriber; a future
# satellite would add its own queue here with subscribe=true.
variable "queues" {
  description = "Consumer queues to create (each gets a DLQ + redrive)."
  type = map(object({
    subscribe         = bool
    max_receive_count = optional(number, 5)
    filter_policy     = optional(string)
  }))
  default = {
    "boots-notifications" = { subscribe = false }
  }
}

variable "tags" {
  description = "Base tags."
  type        = map(string)
  default     = {}
}
