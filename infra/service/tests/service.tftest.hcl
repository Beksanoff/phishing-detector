mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }

  mock_resource "aws_cloudfront_origin_request_policy" {
    defaults        = { id = "all-headers" }
    override_during = plan
  }

  mock_resource "aws_lb" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:eu-north-1:111122223333:loadbalancer/app/triage/0123456789abcdef"
      arn_suffix = "app/triage/0123456789abcdef"
      dns_name   = "internal-triage-0123456789.eu-north-1.elb.amazonaws.com"
    }
    override_during = plan
  }

  mock_resource "aws_lb_target_group" {
    defaults = {
      arn        = "arn:aws:elasticloadbalancing:eu-north-1:111122223333:targetgroup/triage-api/0123456789abcdef"
      arn_suffix = "targetgroup/triage-api/0123456789abcdef"
    }
    override_during = plan
  }
}

mock_provider "aws" {
  alias = "us_east_1"

  mock_resource "aws_wafv2_web_acl" {
    defaults        = { arn = "arn:aws:wafv2:us-east-1:111122223333:global/webacl/triage/1" }
    override_during = plan
  }
}

# Its own values: with those of the mock above, a mix-up of the two groups would go unnoticed.
override_resource {
  target          = aws_lb_target_group.detector
  override_during = plan
  values = {
    arn        = "arn:aws:elasticloadbalancing:eu-north-1:111122223333:targetgroup/triage-detector/fedcba9876543210"
    arn_suffix = "targetgroup/triage-detector/fedcba9876543210"
  }
}

override_data {
  target = data.terraform_remote_state.account
  values = {
    outputs = { permissions_boundary_arn = "arn:aws:iam::111122223333:policy/triage-boundary" }
  }
}

override_data {
  target = data.terraform_remote_state.platform
  values = {
    outputs = {
      vpc_id             = "vpc-1"
      app_subnet_ids     = ["subnet-a", "subnet-b", "subnet-c"]
      security_group_ids = { api = "sg-api", migrate = "sg-migrate", first_admin = "sg-first-admin", detector = "sg-detector" }
      endpoint_ids = {
        "ecr.api" = "vpce-ecr-api", "ecr.dkr" = "vpce-ecr-dkr", logs = "vpce-logs", secretsmanager = "vpce-secrets", cognito-idp = "vpce-cognito"
      }
      kms_key_arns = {
        data = "arn:aws:kms:eu-north-1:111122223333:key/data"
        logs = "arn:aws:kms:eu-north-1:111122223333:key/logs"
      }
      repository_urls = { api = "registry.example/triage/api", detector = "registry.example/triage/detector" }
      repository_arns = {
        api      = "arn:aws:ecr:eu-north-1:111122223333:repository/triage/api"
        detector = "arn:aws:ecr:eu-north-1:111122223333:repository/triage/detector"
      }
      secret_arns = {
        db_app      = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-app"
        cache_url   = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:cache-url"
        first_admin = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:first-admin"
        cookie_key  = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:cookie-key"
        db_owner    = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-owner"
      }
      cognito = {
        user_pool_id  = "eu-north-1_test"
        user_pool_arn = "arn:aws:cognito-idp:eu-north-1:111122223333:userpool/eu-north-1_test"
        client_id     = "client-test"
        issuer        = "https://cognito-idp.eu-north-1.amazonaws.com/eu-north-1_test"
        jwks_url      = "https://cognito-idp.eu-north-1.amazonaws.com/eu-north-1_test/.well-known/jwks.json"
      }
      db                = { identifier = "triage-db", host = "db.example", port = 5432, name = "phishdet" }
      cache_cluster_ids = ["triage-cache-001", "triage-cache-002"]
    }
  }
}

variables {
  allowed_account_ids = ["111122223333"]
  state_bucket        = "triage-tfstate-test"
  domain_name         = "app.example.com"
  hosted_zone_name    = "example.com"
  alarm_email         = "alarms@example.com"
  image_digests = {
    api      = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    detector = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  }
}

# --- the tasks --------------------------------------------------------------------------------------------------------

run "every_container_is_locked_down" {
  command = plan

  assert {
    condition     = toset(keys(local.containers)) == toset(["api", "detector", "migrate", "first-admin"])
    error_message = "Four tasks."
  }

  assert {
    condition = alltrue([
      for container in local.containers :
      container.readonlyRootFilesystem && container.user == "10001" && container.linuxParameters.capabilities.drop == ["ALL"] &&
      container.linuxParameters.tmpfs[0].containerPath == "/tmp" && container.linuxParameters.tmpfs[0].size == 64 &&
      container.stopTimeout == 45 && tostring(container.memory) == aws_ecs_task_definition.main[container.name].memory
    ])
    error_message = "Read-only disk, a 64 MiB /tmp in memory, user 10001, no capabilities, 45 s to stop, the task's memory: in all four."
  }

  assert {
    condition = (
      endswith(local.containers.api.image, "api@sha256:${join("", [for i in range(64) : "a"])}") &&
      endswith(local.containers.detector.image, "detector@sha256:${join("", [for i in range(64) : "b"])}") &&
      local.containers.migrate.image == local.containers.api.image &&
      local.containers.first-admin.image == local.containers.api.image
    )
    error_message = "Images are named by digest, and the two one-off tasks run the api image."
  }

  assert {
    condition = alltrue([
      for name, task in aws_ecs_task_definition.main : jsondecode(task.container_definitions) == jsondecode(jsonencode([local.containers[name]]))
    ])
    error_message = "What the other checks read in local.containers is what each task gets."
  }

  assert {
    condition     = alltrue([for task in aws_ecs_task_definition.main : task.skip_destroy])
    error_message = "Old revisions stay for a rollback."
  }

  assert {
    condition = (
      toset(aws_ecs_service.api.network_configuration[0].security_groups) == toset(["sg-api"]) &&
      toset(aws_ecs_service.detector.network_configuration[0].security_groups) == toset(["sg-detector"])
    )
    error_message = "In the api's group the detector could reach Cognito, the database and the cache."
  }
}

run "two_tasks_may_call_cognito" {
  command = plan

  override_resource {
    target          = aws_iam_role.task["api"]
    override_during = plan
    values          = { arn = "arn:aws:iam::111122223333:role/triage-api-task", id = "triage-api-task" }
  }

  override_resource {
    target          = aws_iam_role.task["first-admin"]
    override_during = plan
    values          = { arn = "arn:aws:iam::111122223333:role/triage-first-admin-task", id = "triage-first-admin-task" }
  }

  assert {
    condition = { for name, task in aws_ecs_task_definition.main : name => coalesce(task.task_role_arn, "none") } == {
      api         = "arn:aws:iam::111122223333:role/triage-api-task"
      first-admin = "arn:aws:iam::111122223333:role/triage-first-admin-task"
      detector    = "none"
      migrate     = "none"
    }
    error_message = "The detector reads hostile mail and migrate owns the database: neither may have AWS rights of its own."
  }

  # Written out, so that a new right has to be added here too.
  assert {
    condition = { for name, policy in local.task_policies : name => toset(flatten(policy.Statement[*].Action)) } == {
      api = toset([
        "cognito-idp:AdminInitiateAuth", "cognito-idp:AdminRespondToAuthChallenge", "cognito-idp:AdminUserGlobalSignOut",
        "cognito-idp:AdminRevokeUserSession", "cognito-idp:AdminSetUserPassword", "cognito-idp:AdminCreateUser",
        "cognito-idp:AdminAddUserToGroup", "cognito-idp:AdminRemoveUserFromGroup", "cognito-idp:AdminListGroupsForUser",
        "cognito-idp:AdminDisableUser", "cognito-idp:AdminEnableUser", "cognito-idp:ListUsersInGroup",
      ])
      first-admin = toset([
        "cognito-idp:SetUserPoolSessionConfiguration", "cognito-idp:CreateGroup", "cognito-idp:AdminCreateUser",
        "cognito-idp:AdminListGroupsForUser", "cognito-idp:AdminAddUserToGroup",
      ])
    }
    error_message = "Exactly the calls each of the two makes."
  }

  assert {
    condition = alltrue([
      for statement in flatten([for policy in local.task_policies : policy.Statement]) :
      statement.Resource == ["arn:aws:cognito-idp:eu-north-1:111122223333:userpool/eu-north-1_test"] &&
      statement.Condition == { StringEquals = { "aws:SourceVpce" = ["vpce-cognito"] } }
    ])
    error_message = "On our pool only, and only through our endpoint."
  }

  assert {
    condition = (
      { for name, policy in aws_iam_role_policy.task : name => policy.role } == { api = "triage-api-task", first-admin = "triage-first-admin-task" } &&
      alltrue([for name, policy in aws_iam_role_policy.task : jsondecode(policy.policy) == jsondecode(jsonencode(local.task_policies[name]))])
    )
    error_message = "Each of the two roles gets its own list."
  }

  assert {
    condition = alltrue([
      for role in aws_iam_role.task :
      role.permissions_boundary == "arn:aws:iam::111122223333:policy/triage-boundary" &&
      jsondecode(role.assume_role_policy).Statement[0].Condition.StringEquals["aws:SourceAccount"] == "111122223333"
    ])
    error_message = "Every role carries the account's permissions boundary, and only tasks of this account get these two."
  }
}

run "no_task_signs_in_at_a_stand_in" {
  command = plan

  assert {
    condition = alltrue([
      for name in flatten([for container in local.containers : concat(container.environment[*].name, container.secrets[*].name)]) :
      !can(regex("^(COGNITO_ENDPOINT|AWS_ENDPOINT_URL|BASIC_AUTH_)", name))
    ])
    error_message = "These settings send sign-ins somewhere else than to Cognito, or belong to the shared password that is gone."
  }

  assert {
    condition = alltrue([
      for name in ["api", "first-admin"] :
      startswith(local.tasks[name].environment.COGNITO_JWKS_URL, "https://cognito-idp.${var.region}.amazonaws.com/")
    ])
    error_message = "The keys that every sign-in is checked with must come from Cognito itself."
  }
}

run "the_first_admin_command" {
  command = plan

  override_resource {
    target          = aws_ecs_task_definition.main["first-admin"]
    override_during = plan
    values          = { arn = "arn:aws:ecs:eu-north-1:111122223333:task-definition/triage-first-admin:1" }
  }

  override_resource {
    target          = aws_ecs_task_definition.main["migrate"]
    override_during = plan
    values          = { arn = "arn:aws:ecs:eu-north-1:111122223333:task-definition/triage-migrate:1" }
  }

  override_resource {
    target          = aws_ecs_task_definition.main["api"]
    override_during = plan
    values          = { arn = "arn:aws:ecs:eu-north-1:111122223333:task-definition/triage-api:1" }
  }

  override_resource {
    target          = aws_ecs_task_definition.main["detector"]
    override_during = plan
    values          = { arn = "arn:aws:ecs:eu-north-1:111122223333:task-definition/triage-detector:1" }
  }

  assert {
    condition = (
      strcontains(local.run_once.first-admin, "task-definition/triage-first-admin:1 ") && strcontains(local.run_once.first-admin, "securityGroups=[sg-first-admin]") &&
      strcontains(local.run_once.migrate, "task-definition/triage-migrate:1 ") && strcontains(local.run_once.migrate, "securityGroups=[sg-migrate]")
    )
    error_message = "Each one-off task runs with its own definition, in its own security group."
  }

  assert {
    condition = output.release_commands.first_admin == join("", [
      "${local.run_once.first-admin} --overrides 'containerOverrides=[{name=${local.containers.first-admin.name},",
      "environment=[{name=ORG_NAME,value=<organisation>},{name=ORG_ADMIN,value=<login>}]}]'",
    ])
    error_message = "ECS refuses an override that names no container of the task."
  }

  assert {
    condition     = output.release_commands["8_smoke_test"] == "python scripts/smoke_test.py ${output.site_url}"
    error_message = "The last step: a wrong database password passes both health checks."
  }

  assert {
    condition     = alltrue([for command in output.release_commands : !strcontains(command, "\"")])
    error_message = "\"terraform output\" prints a double quote with a backslash before it, and a pasted command then fails."
  }

  assert {
    condition     = !can(local.tasks.first-admin.environment.ORG_NAME) && !can(local.tasks.first-admin.environment.ORG_ADMIN)
    error_message = "A name that stands in the repository could be locked by anybody."
  }
}

run "health_checks_where_there_is_a_server" {
  command = plan

  assert {
    condition = (
      strcontains(local.containers.api.healthCheck.command[3], "/dev/tcp/127.0.0.1/8000") && strcontains(local.containers.api.healthCheck.command[3], "GET /healthz ") && local.containers.api.healthCheck.startPeriod == 120 &&
      strcontains(local.containers.detector.healthCheck.command[3], "127.0.0.1:8080/healthz") && local.containers.detector.healthCheck.startPeriod == 10
    )
    error_message = "ECS ignores the images' own checks, so the api and the detector need theirs here."
  }

  # The other way round, a slow start would get the container replaced, or people would come before the start is over.
  assert {
    condition     = aws_lb_target_group.api.health_check[0].path == "/readyz" && aws_ecs_service.api.health_check_grace_period_seconds == 180
    error_message = "The load balancer asks whether people may come, the container's check whether the api answers at all."
  }

  assert {
    condition     = strcontains(file("../../backend/Dockerfile"), "--start-period=${local.containers.api.healthCheck.startPeriod}s")
    error_message = "The api gets the same time to start here and in backend/Dockerfile."
  }

  assert {
    condition = alltrue([
      for name in ["migrate", "first-admin"] :
      !can(local.containers[name].healthCheck) && !can(local.containers[name].portMappings) && local.containers[name].command == ["--spring.profiles.active=${name}"]
    ])
    error_message = "The two one-off tasks have no server; their result is the exit code."
  }
}

run "settings_the_app_reads" {
  command = plan

  assert {
    condition = local.tasks.api.environment == {
      DB_HOST = "db.example", DB_PORT = "5432", DB_NAME = "phishdet", DB_SSLMODE = "verify-full", DB_SSLROOTCERT = "/app/rds-ca.pem"
      DB_USER = "phishdet_app", DETECTOR_URL = "http://internal-triage-0123456789.eu-north-1.elb.amazonaws.com:8080"

      COGNITO_REGION       = "eu-north-1"
      COGNITO_USER_POOL_ID = "eu-north-1_test"
      COGNITO_CLIENT_ID    = "client-test"
      COGNITO_ISSUER       = "https://cognito-idp.eu-north-1.amazonaws.com/eu-north-1_test"
      COGNITO_JWKS_URL     = "https://cognito-idp.eu-north-1.amazonaws.com/eu-north-1_test/.well-known/jwks.json"
    }
    error_message = "Plain settings of the api."
  }

  assert {
    condition = { for secret in local.containers.api.secrets : secret.name => secret.valueFrom } == {
      DB_PASSWORD = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-app"
      CACHE_URL   = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:cache-url"
      COOKIE_KEY  = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:cookie-key"
    }
    error_message = "Secrets of the api."
  }

  assert {
    condition = { for secret in local.containers.migrate.secrets : secret.name => secret.valueFrom } == {
      DB_MIGRATION_USER     = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-owner:username::"
      DB_MIGRATION_PASSWORD = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-owner:password::"
      APP_DB_PASSWORD       = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-app"
    }
    error_message = "Secrets of migrate."
  }

  assert {
    condition = { for secret in local.containers.first-admin.secrets : secret.name => secret.valueFrom } == {
      ORG_ADMIN_PASSWORD = "arn:aws:secretsmanager:eu-north-1:111122223333:secret:first-admin"
    }
    error_message = "Secrets of first-admin."
  }

  assert {
    condition     = local.tasks.detector.environment == { DETECTOR_WORKERS = "4" } && length(local.containers.detector.secrets) == 0
    error_message = "The detector reads hostile mail, so it gets no secret at all."
  }
}

run "each_role_reads_only_its_own_secrets" {
  command = plan

  assert {
    condition = {
      for name, policy in local.execution_policies : name =>
      toset(flatten([for statement in policy.Statement : statement.Resource if contains(statement.Action, "secretsmanager:GetSecretValue")]))
      } == {
      api = toset([
        "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-app",
        "arn:aws:secretsmanager:eu-north-1:111122223333:secret:cache-url",
        "arn:aws:secretsmanager:eu-north-1:111122223333:secret:cookie-key",
      ])
      first-admin = toset(["arn:aws:secretsmanager:eu-north-1:111122223333:secret:first-admin"])
      detector    = toset([])
      migrate = toset([
        "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-owner",
        "arn:aws:secretsmanager:eu-north-1:111122223333:secret:db-app",
      ])
    }
    error_message = "A role may read exactly the secrets of its own task."
  }

  assert {
    condition = alltrue([
      for name in ["api", "migrate", "first-admin"] : one([
        for statement in local.execution_policies[name].Statement : statement if contains(statement.Action, "kms:Decrypt")
        ]) == {
        Sid       = "DecryptOwnSecrets"
        Effect    = "Allow"
        Action    = ["kms:Decrypt"]
        Resource  = ["arn:aws:kms:eu-north-1:111122223333:key/data"]
        Condition = { StringEquals = { "kms:ViaService" = "secretsmanager.eu-north-1.amazonaws.com" } }
      }
    ])
    error_message = "Without the key no secret can be read, and the key may be used for secrets only."
  }

  assert {
    condition     = alltrue([for action in flatten(local.execution_policies.detector.Statement[*].Action) : contains(["ecr", "logs"], split(":", action)[0])])
    error_message = "The detector has no secrets, so its role gets neither the key nor the right to read one."
  }

  assert {
    condition = alltrue([
      for policy in local.execution_policies : one([
        for statement in policy.Statement : toset(statement.Condition.StringEquals["aws:SourceVpce"]) if contains(statement.Action, "ecr:BatchGetImage")
      ]) == toset(["vpce-ecr-api", "vpce-ecr-dkr"])
    ])
    error_message = "Images are pulled only through our two registry endpoints."
  }

  assert {
    condition = alltrue([
      for name in ["api", "migrate", "first-admin"] : one([
        for statement in local.execution_policies[name].Statement : statement.Condition.StringEquals["aws:SourceVpce"] if contains(statement.Action, "secretsmanager:GetSecretValue")
      ]) == ["vpce-secrets"]
    ])
    error_message = "Secrets are read only through our endpoint."
  }

  assert {
    condition     = alltrue([for role in aws_iam_role.execution : role.permissions_boundary == "arn:aws:iam::111122223333:policy/triage-boundary"])
    error_message = "Every role carries the account's permissions boundary."
  }
}

# --- the services -----------------------------------------------------------------------------------------------------

run "nothing_runs_before_the_first_migration" {
  command = plan

  assert {
    condition     = aws_ecs_service.api.desired_count == 0 && aws_ecs_service.detector.desired_count == 0
    error_message = "Both services start with no tasks."
  }

  assert {
    condition     = length(aws_appautoscaling_target.main) == 0 && length(aws_appautoscaling_policy.main) == 0
    error_message = "Autoscaling is off by default."
  }

  assert {
    condition     = length([for name in keys(aws_cloudwatch_metric_alarm.main) : name if endswith(name, "_tasks") || contains(["api_healthy_targets", "detector_healthy_targets"], name)]) == 0
    error_message = "Alarms on the number of tasks would ring at once."
  }
}

run "autoscaling_brings_its_alarms" {
  command = plan

  variables {
    autoscaling_enabled = true
  }

  assert {
    condition     = alltrue([for target in aws_appautoscaling_target.main : target.min_capacity == 3 && target.max_capacity == 6]) && length(aws_appautoscaling_target.main) == 2
    error_message = "Both services run 3 to 6 tasks."
  }

  assert {
    condition = { for name, policy in aws_appautoscaling_policy.main : name => join(" ", [
      policy.target_tracking_scaling_policy_configuration[0].predefined_metric_specification[0].predefined_metric_type,
      policy.target_tracking_scaling_policy_configuration[0].target_value,
      ]) } == {
      api      = "ECSServiceAverageCPUUtilization 60"
      detector = "ECSServiceAverageCPUUtilization 60"
    }
    error_message = "Both grow by the average use of the processor, at 60 %."
  }

  assert {
    condition = alltrue([
      for name in ["api_tasks", "detector_tasks"] :
      aws_cloudwatch_metric_alarm.main[name].metric_name == "LiveTaskCount" && aws_cloudwatch_metric_alarm.main[name].treat_missing_data == "breaching"
    ])
    error_message = "ECS sends no data for a service without tasks, so missing data must ring."
  }

  assert {
    condition = { for name in ["api_healthy_targets", "detector_healthy_targets"] : name => aws_cloudwatch_metric_alarm.main[name].dimensions } == {
      api_healthy_targets      = tomap({ LoadBalancer = "app/triage/0123456789abcdef", TargetGroup = "targetgroup/triage-api/0123456789abcdef" })
      detector_healthy_targets = tomap({ LoadBalancer = "app/triage/0123456789abcdef", TargetGroup = "targetgroup/triage-detector/fedcba9876543210" })
    }
    error_message = "Each alarm watches its own target group."
  }

  assert {
    condition = alltrue([
      for alarm in [aws_cloudwatch_metric_alarm.main["api_healthy_targets"], aws_cloudwatch_metric_alarm.main["detector_healthy_targets"]] :
      alarm.metric_name == "HealthyHostCount" && alarm.statistic == "Minimum" && alarm.threshold == 2 &&
      alarm.comparison_operator == "LessThanThreshold" && alarm.treat_missing_data == "breaching"
    ])
    error_message = "Fewer than two healthy tasks ring, and so does no data."
  }
}

run "a_bad_release_goes_back" {
  command = plan

  assert {
    condition = alltrue([
      for service in [aws_ecs_service.api, aws_ecs_service.detector] :
      service.deployment_minimum_healthy_percent == 100 &&
      service.deployment_circuit_breaker[0].enable && service.deployment_circuit_breaker[0].rollback &&
      service.alarms[0].enable && service.alarms[0].rollback && service.platform_version == "1.4.0" && !service.enable_execute_command
    ])
    error_message = "All tasks stay up during a rollout, and a failed one is rolled back."
  }

  assert {
    condition = alltrue([
      for service in [aws_ecs_service.api, aws_ecs_service.detector] :
      service.deployment_configuration[0].strategy == "ROLLING" && service.deployment_configuration[0].bake_time_in_minutes == "8"
    ])
    error_message = "ECS watches the alarms for 8 minutes more; without the strategy the provider doesn't send the time."
  }

  assert {
    condition = (
      toset(aws_ecs_service.api.alarms[0].alarm_names) == toset(["triage-alb-5xx", "triage-target-5xx", "triage-scan-errors"]) &&
      toset(aws_ecs_service.detector.alarms[0].alarm_names) == toset(["triage-scan-errors"])
    )
    error_message = "Only error alarms may stop a rollout."
  }

}

run "the_detector_stands_behind_the_same_balancer" {
  command = plan

  assert {
    condition = (
      aws_lb_target_group.detector.port == 8080 && aws_lb_target_group.detector.protocol == "HTTP" &&
      aws_lb_target_group.detector.target_type == "ip" && aws_lb_target_group.detector.vpc_id == "vpc-1" &&
      aws_lb_target_group.detector.load_balancing_algorithm_type == "least_outstanding_requests"
    )
    error_message = "Tasks are addresses, and the detector with the fewest open calls gets the next mail."
  }

  assert {
    condition     = tonumber(aws_lb_target_group.detector.deregistration_delay) == 15
    error_message = "A detector that leaves finishes its calls first: the longest takes 11 s."
  }

  assert {
    condition = (
      aws_lb_target_group.detector.health_check[0].path == "/healthz" && aws_lb_target_group.detector.health_check[0].matcher == "200" &&
      aws_lb_target_group.detector.health_check[0].interval == 10 && aws_lb_target_group.detector.health_check[0].timeout == 5 &&
      aws_lb_target_group.detector.health_check[0].healthy_threshold == 2 && aws_lb_target_group.detector.health_check[0].unhealthy_threshold == 3
    )
    error_message = "Asked every 10 s; two good answers bring a detector in, three bad ones take it out."
  }

  assert {
    condition = (
      aws_lb_listener.detector.load_balancer_arn == aws_lb.main.arn && aws_lb_listener.detector.protocol == "HTTP" && aws_lb_listener.detector.port == 8080
    )
    error_message = "Port 8080 of the balancer that is already there: a second one would cost by the hour."
  }

  assert {
    condition = (
      endswith(aws_lb_listener.https.default_action[0].target_group_arn, "targetgroup/triage-api/0123456789abcdef") &&
      endswith(aws_lb_listener.detector.default_action[0].target_group_arn, "targetgroup/triage-detector/fedcba9876543210")
    )
    error_message = "People reach the api, and the api reaches the detector, never the other way round."
  }

  assert {
    condition = (
      endswith(one(aws_ecs_service.api.load_balancer).target_group_arn, "targetgroup/triage-api/0123456789abcdef") &&
      endswith(one(aws_ecs_service.detector.load_balancer).target_group_arn, "targetgroup/triage-detector/fedcba9876543210")
    )
    error_message = "Each service puts its tasks into its own target group."
  }

  assert {
    condition = (
      one(aws_ecs_service.detector.load_balancer).container_name == local.containers.detector.name &&
      one(aws_ecs_service.detector.load_balancer).container_port == local.containers.detector.portMappings[0].containerPort &&
      length(aws_ecs_service.detector.service_registries) == 0 && aws_ecs_service.detector.health_check_grace_period_seconds == 60
    )
    error_message = "The balancer sends to the detector's own port, and a new task gets a minute to become healthy."
  }

  # A plan doesn't show the order, so this reads the code.
  assert {
    condition     = length(aws_ecs_service.detector.load_balancer) == 1 && strcontains(file("services.tf"), "depends_on = [aws_lb_listener.detector]")
    error_message = "ECS refuses a target group that no listener uses yet."
  }
}

# --- the way in -------------------------------------------------------------------------------------------------------

run "https_only_behind_cloudfront" {
  command = plan

  assert {
    condition = (
      aws_lb.main.internal && aws_lb.main.desync_mitigation_mode == "strictest" && aws_lb.main.drop_invalid_header_fields &&
      aws_lb.main.preserve_host_header && aws_lb.main.enable_deletion_protection
    )
    error_message = "An internal load balancer that refuses doubtful requests."
  }

  assert {
    condition     = aws_lb_listener.https.protocol == "HTTPS" && aws_lb_listener.https.port == 443 && startswith(aws_lb_listener.https.ssl_policy, "ELBSecurityPolicy-TLS13-1-2-")
    error_message = "TLS 1.2 or newer on port 443."
  }

  assert {
    condition = (
      aws_cloudfront_vpc_origin.alb.vpc_origin_endpoint_config[0].origin_protocol_policy == "https-only" &&
      toset(aws_cloudfront_vpc_origin.alb.vpc_origin_endpoint_config[0].origin_ssl_protocols[0].items) == toset(["TLSv1.2"])
    )
    error_message = "CloudFront reaches the load balancer over HTTPS only, and TLS 1.2 is the oldest version allowed."
  }

  assert {
    condition     = one(aws_cloudfront_distribution.main.origin).vpc_origin_config[0].origin_read_timeout == 60 && aws_lb.main.idle_timeout == 60
    error_message = "CloudFront waits for an answer as long as the load balancer does."
  }

  assert {
    condition = alltrue([
      for rule in concat(values(aws_vpc_security_group_ingress_rule.in), values(aws_vpc_security_group_egress_rule.out)) :
      rule.cidr_ipv4 == null && rule.cidr_ipv6 == null
    ])
    error_message = "Rules name a group, never an address range such as 0.0.0.0/0."
  }
}

run "the_site_answers_on_its_own_name" {
  command = plan

  assert {
    condition     = aws_cloudfront_distribution.main.aliases == toset(["app.example.com"])
    error_message = "Without the alias CloudFront refuses the name."
  }

  assert {
    condition = (
      !aws_cloudfront_distribution.main.is_ipv6_enabled &&
      aws_route53_record.site.type == "A" && aws_route53_record.site.name == "app.example.com"
    )
    error_message = "IPv4 only: the limits per address count each IPv6 address alone, and one host has a whole block of them."
  }

  assert {
    condition     = aws_acm_certificate.cloudfront.domain_name == "app.example.com" && aws_acm_certificate.alb.domain_name == "app.example.com"
    error_message = "Both certificates carry the site's name."
  }

  assert {
    condition     = aws_cloudfront_distribution.main.viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2021"
    error_message = "Browsers need TLS 1.2 or newer."
  }
}

run "cloudfront_passes_the_cookies_on_and_keeps_nothing" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_origin_request_policy.all_headers.headers_config[0].header_behavior == "allViewerAndWhitelistCloudFront" &&
      one(aws_cloudfront_origin_request_policy.all_headers.headers_config[0].headers).items == toset(["CloudFront-Viewer-Address"]) &&
      alltrue([
        for behavior in concat(aws_cloudfront_distribution.main.ordered_cache_behavior, aws_cloudfront_distribution.main.default_cache_behavior) :
        behavior.origin_request_policy_id == aws_cloudfront_origin_request_policy.all_headers.id
      ])
    )
    error_message = "Every header goes on, on every path."
  }

  assert {
    condition = (
      aws_cloudfront_origin_request_policy.all_headers.cookies_config[0].cookie_behavior == "whitelist" &&
      one(aws_cloudfront_origin_request_policy.all_headers.cookies_config[0].cookies).items == toset(["__Host-Http-access", "__Host-Http-refresh"])
    )
    error_message = "Without the two cookies nobody stays signed in; any other cookie is none of the api's business."
  }

  assert {
    condition     = length(aws_cloudfront_distribution.main.logging_config) == 0
    error_message = "This block is where cookies could be switched on for CloudFront's log."
  }

  assert {
    condition = (
      data.aws_cloudfront_cache_policy.disabled.name == "Managed-CachingDisabled" &&
      alltrue([
        for behavior in concat(aws_cloudfront_distribution.main.ordered_cache_behavior, aws_cloudfront_distribution.main.default_cache_behavior) :
        behavior.cache_policy_id == data.aws_cloudfront_cache_policy.disabled.id
      ])
    )
    error_message = "Nothing is cached."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.main.ordered_cache_behavior[0].path_pattern == "/api/*" &&
      contains(aws_cloudfront_distribution.main.ordered_cache_behavior[0].allowed_methods, "POST") &&
      aws_cloudfront_distribution.main.ordered_cache_behavior[0].viewer_protocol_policy == "https-only" &&
      aws_cloudfront_distribution.main.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https"
    )
    error_message = "The API takes a POST and refuses plain HTTP, the pages redirect."
  }
}

# --- the web firewall -------------------------------------------------------------------------------------------------

# The names are written out here on purpose: AWS ignores a misspelled one, so the code can't check itself.
run "body_rules_only_count" {
  command = plan

  assert {
    condition = {
      for rule in aws_wafv2_web_acl.main.rule : rule.name => toset(flatten([
        for group in rule.statement[0].managed_rule_group_statement : [
          for override in group.rule_action_override : override.name if length(override.action_to_use[0].count) == 1
        ]
      ])) if length(rule.statement[0].managed_rule_group_statement) == 1
      } == {
      AWSManagedRulesAmazonIpReputationList = toset([])
      AWSManagedRulesCommonRuleSet = toset([
        "SizeRestrictions_BODY", "EC2MetaDataSSRF_BODY", "GenericLFI_BODY", "GenericRFI_BODY", "CrossSiteScripting_BODY",
      ])
      AWSManagedRulesKnownBadInputsRuleSet = toset([
        "JavaDeserializationRCE_BODY", "Log4JRCE_BODY", "ReactJSRCE_BODY",
        "Java4Shell_BODY", "Ruby2Shell_MethodOverride_BODY", "Ruby2Shell_MULTIPARTMETHOD",
      ])
    }
    error_message = "Every rule that reads the body counts, and no other rule does."
  }

  assert {
    condition = alltrue([
      for rule in aws_wafv2_web_acl.main.rule : length(rule.override_action[0].none) == 1 if length(rule.statement[0].managed_rule_group_statement) == 1
    ])
    error_message = "No managed group may be switched to counting as a whole."
  }
}

run "the_rate_limit_covers_every_path" {
  command = plan

  assert {
    condition = one([
      for rule in aws_wafv2_web_acl.main.rule :
      length(rule.action[0].block) == 1 &&
      rule.statement[0].rate_based_statement[0].aggregate_key_type == "IP" &&
      length(rule.statement[0].rate_based_statement[0].scope_down_statement) == 0
      if rule.name == "requests-per-address"
    ])
    error_message = "One limit per address, with no narrowing to some paths."
  }

  assert {
    condition = one([
      for rule in aws_wafv2_web_acl.main.rule :
      length(rule.action[0].block) == 1 && rule.priority < 10 &&
      rule.statement[0].rate_based_statement[0].aggregate_key_type == "IP" &&
      rule.statement[0].rate_based_statement[0].limit == 100 &&
      rule.statement[0].rate_based_statement[0].evaluation_window_sec == 300
      if rule.name == "sign-ins-per-address"
    ])
    error_message = "100 sign-ins from one address in 5 minutes, and no more."
  }

  assert {
    condition = toset(flatten([
      for rule in aws_wafv2_web_acl.main.rule : [
        for part in rule.statement[0].rate_based_statement[0].scope_down_statement[0].and_statement[0].statement : [
          for match in part.byte_match_statement :
          "${length(match.field_to_match[0].method) == 1 ? "method" : length(match.field_to_match[0].uri_path) == 1 ? "path" : "?"} ${match.positional_constraint} ${match.search_string} ${one(match.text_transformation).type}"
        ]
      ] if rule.name == "sign-ins-per-address"
    ])) == toset(["method EXACTLY POST NONE", "path EXACTLY /api/session URL_DECODE"])
    error_message = "It counts POST /api/session, also when a letter of the path is written as a percent code."
  }

  assert {
    condition     = aws_wafv2_web_acl.main.scope == "CLOUDFRONT" && aws_cloudfront_distribution.main.web_acl_id == aws_wafv2_web_acl.main.arn
    error_message = "The firewall must stand in front of our distribution."
  }
}

run "firewall_logs_hide_mail_and_sign_ins" {
  command = plan

  assert {
    condition = {
      for protection in aws_wafv2_web_acl.main.data_protection_config[0].data_protection :
      protection.field[0].field_type => protection.action
    } == { BODY = "SUBSTITUTION", SINGLE_HEADER = "SUBSTITUTION" }
    error_message = "Neither a mail nor a password nor a cookie may reach the firewall's log."
  }

  assert {
    condition = toset(one([
      for protection in aws_wafv2_web_acl.main.data_protection_config[0].data_protection :
      protection.field[0].field_keys if protection.field[0].field_type == "SINGLE_HEADER"
    ])) == toset(["authorization", "cookie"])
    error_message = "The protected headers must be the ones that can carry a sign-in."
  }

  assert {
    condition     = toset([for field in aws_wafv2_web_acl_logging_configuration.main.redacted_fields : field.single_header[0].name]) == toset(["authorization", "cookie"])
    error_message = "The log's own setting hides the same headers."
  }
}

# --- the logs ---------------------------------------------------------------------------------------------------------

run "one_writer_per_log_bucket" {
  command = plan

  assert {
    condition = {
      for name, policy in local.log_bucket_policies : name => join(",", distinct([for statement in policy.Statement : statement.Principal.Service if statement.Effect == "Allow"]))
      } == {
      alb        = "logdelivery.elasticloadbalancing.amazonaws.com"
      cloudfront = "delivery.logs.amazonaws.com"
      waf        = "delivery.logs.amazonaws.com"
    }
    error_message = "Only the service whose logs a bucket keeps may write to it."
  }

  assert {
    condition = alltrue(flatten([
      for policy in local.log_bucket_policies : [
        for statement in policy.Statement :
        strcontains(jsonencode(statement.Condition), "111122223333") if statement.Effect == "Allow"
      ]
    ]))
    error_message = "And only on behalf of this account."
  }

  assert {
    condition     = startswith(aws_s3_bucket.logs["waf"].bucket_prefix, "aws-waf-logs-")
    error_message = "AWS takes firewall logs only into a bucket with this start of the name."
  }
}

run "failures_in_the_log_become_metrics" {
  command = plan

  assert {
    condition     = aws_cloudwatch_log_metric_filter.api["HistoryErrors"].pattern == "{ ($.event = \"history_read_failed\") || ($.event = \"history_write_failed\") }"
    error_message = "The filter must be valid CloudWatch syntax."
  }

  assert {
    condition     = aws_cloudwatch_log_metric_filter.api["SignInFailures"].pattern == "{ ($.event = \"request\") && ($.method = \"POST\") && ($.path = \"/api/session\") && ($.status = 401) }"
    error_message = "Refused sign-ins are counted from the request line, and nothing else that gets a 401."
  }

  assert {
    condition = (
      toset(local.log_metrics.SignInServiceErrors) == toset(["idp_unavailable", "jwks_unavailable", "session_tracking_off", "unexpected_challenge"]) &&
      aws_cloudwatch_metric_alarm.main["sign_in_service_errors"].metric_name == "SignInServiceErrors"
    )
    error_message = "The four ways in which nobody can sign in ring."
  }

  assert {
    condition     = toset(local.log_metrics.ScanErrors) == toset(["detector_unavailable", "analysis_failed", "sha_mismatch", "unhandled_error"])
    error_message = "The four ways a scan fails."
  }
}

run "the_apis_errors_are_not_the_detectors" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.main["target_5xx"].metric_name == "HTTPCode_Target_5XX_Count" &&
      aws_cloudwatch_metric_alarm.main["target_5xx"].dimensions == tomap({ LoadBalancer = "app/triage/0123456789abcdef", TargetGroup = "targetgroup/triage-api/0123456789abcdef" })
    )
    error_message = "This alarm speaks of the api, so it counts the api's answers only."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.main["alb_5xx"].dimensions == tomap({ LoadBalancer = "app/triage/0123456789abcdef" }) &&
      strcontains(aws_cloudwatch_metric_alarm.main["alb_5xx"].alarm_description, "detector")
    )
    error_message = "AWS has no such count per target group, so the alarm must say that the detector is in it."
  }

  # Every line of the balancer on the dashboard, by its metric: which target group it shows, or the whole balancer.
  assert {
    condition = toset([
      for line in flatten([
        for widget in jsondecode(aws_cloudwatch_dashboard.main.dashboard_body).widgets : [
          for metric in try(widget.properties.metrics, []) : join(" ", slice(metric, 1, length(metric) - 1)) if metric[0] == "AWS/ApplicationELB"
        ]
      ]) : line
      ]) == toset([
      "HealthyHostCount TargetGroup targetgroup/triage-api/0123456789abcdef LoadBalancer app/triage/0123456789abcdef",
      "HTTPCode_Target_2XX_Count TargetGroup targetgroup/triage-api/0123456789abcdef LoadBalancer app/triage/0123456789abcdef",
      "HTTPCode_Target_4XX_Count TargetGroup targetgroup/triage-api/0123456789abcdef LoadBalancer app/triage/0123456789abcdef",
      "HTTPCode_Target_5XX_Count TargetGroup targetgroup/triage-api/0123456789abcdef LoadBalancer app/triage/0123456789abcdef",
      "TargetResponseTime TargetGroup targetgroup/triage-api/0123456789abcdef LoadBalancer app/triage/0123456789abcdef",
      "HTTPCode_ELB_5XX_Count LoadBalancer app/triage/0123456789abcdef",
    ])
    error_message = "The charts show the api's group; the balancer's own 5xx exist only for all of it, and with a group that line would stay empty."
  }
}

run "the_api_has_twice_the_memory" {
  command = plan

  assert {
    condition     = { for name, task in aws_ecs_task_definition.main : name => "${task.cpu}/${task.memory}" } == { api = "512/2048", detector = "512/1024", migrate = "512/1024", first-admin = "512/1024" }
    error_message = "CPU units and MiB, as measured; the price in docs/aws_target.md is for these."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.main["api_memory"].metric_name == "MemoryUtilization" && aws_cloudwatch_metric_alarm.main["api_memory"].statistic == "Maximum" &&
      aws_cloudwatch_metric_alarm.main["api_memory"].dimensions == tomap({ ClusterName = "triage", ServiceName = "api" }) && aws_cloudwatch_metric_alarm.main["api_memory"].threshold == 85 &&
      aws_cloudwatch_metric_alarm.main["api_memory"].datapoints_to_alarm == 2 && aws_cloudwatch_metric_alarm.main["api_memory"].evaluation_periods == 3
    )
    error_message = "The fullest task counts, not the average of all."
  }
}

run "a_short_burst_of_errors_rings_nobody" {
  command = plan

  assert {
    condition = {
      for name in ["alb_5xx", "target_5xx", "history_errors", "sign_in_service_errors", "scan_errors"] : name => join(" ", [
        aws_cloudwatch_metric_alarm.main[name].statistic, aws_cloudwatch_metric_alarm.main[name].threshold,
        "in", aws_cloudwatch_metric_alarm.main[name].period, "s,",
        coalesce(aws_cloudwatch_metric_alarm.main[name].datapoints_to_alarm, aws_cloudwatch_metric_alarm.main[name].evaluation_periods),
        "of", aws_cloudwatch_metric_alarm.main[name].evaluation_periods,
      ])
      } == {
      alb_5xx                = "Sum 5 in 60 s, 2 of 3"
      target_5xx             = "Sum 5 in 60 s, 2 of 3"
      history_errors         = "Sum 1 in 60 s, 3 of 5"
      sign_in_service_errors = "Sum 1 in 60 s, 3 of 10"
      scan_errors            = "Sum 5 in 60 s, 3 of 3"
    }
    error_message = "Bad minutes count, not single events: one alone would send a mail for every busy moment."
  }

  assert {
    condition = alltrue([
      for name in ["alb_5xx", "target_5xx", "history_errors", "sign_in_service_errors", "scan_errors"] :
      aws_cloudwatch_metric_alarm.main[name].comparison_operator == "GreaterThanOrEqualToThreshold" && aws_cloudwatch_metric_alarm.main[name].treat_missing_data == "notBreaching"
    ])
    error_message = "A minute without an error has no data, and that is a good minute."
  }
}

# --- the variables ----------------------------------------------------------------------------------------------------

run "a_name_outside_the_zone_is_refused" {
  command = plan

  variables {
    domain_name = "app.example.org"
  }

  expect_failures = [var.domain_name]
}

run "a_tag_is_not_a_digest" {
  command = plan

  variables {
    image_digests = { api = "latest", detector = "latest" }
  }

  expect_failures = [var.image_digests]
}

run "an_empty_account_list_is_refused" {
  command = plan

  variables {
    allowed_account_ids = []
  }

  expect_failures = [var.allowed_account_ids]
}

# --- who may connect --------------------------------------------------------------------------------------------------

# The last run, because it applies: CloudFront's group can be looked up only when its VPC origin exists. The providers
# are mocks, so nothing is created.
run "who_may_talk_to_the_balancer" {
  command = apply

  plan_options {
    target = [aws_vpc_security_group_ingress_rule.in, aws_vpc_security_group_egress_rule.out]
  }

  override_data {
    target = data.aws_security_group.cloudfront
    values = { id = "sg-cloudfront" }
  }

  override_resource {
    target = aws_security_group.alb
    values = { id = "sg-alb" }
  }

  # Not the mock at the top: values made up during the plan change again in an apply.
  override_resource {
    target          = aws_lb.main
    override_during = apply
    values          = { arn = "arn:aws:elasticloadbalancing:eu-north-1:111122223333:loadbalancer/app/triage/0123456789abcdef" }
  }

  assert {
    condition = { for name, rule in aws_vpc_security_group_ingress_rule.in : name => "${rule.referenced_security_group_id} > ${rule.security_group_id}:${rule.from_port}-${rule.to_port}" } == {
      cloudfront_to_alb = "sg-cloudfront > sg-alb:443-443"
      alb_to_api        = "sg-alb > sg-api:8000-8000"
      api_to_alb        = "sg-api > sg-alb:8080-8080"
      alb_to_detector   = "sg-alb > sg-detector:8080-8080"
    }
    error_message = "CloudFront may reach port 443 and the api port 8080 of the load balancer, only the load balancer reaches the two services."
  }

  assert {
    condition     = one(data.aws_security_group.cloudfront.filter).values == toset(["CloudFront-VPCOrigins-Service-SG*"])
    error_message = "The group that CloudFront makes for VPC origins, not any other."
  }

  assert {
    condition = { for name, rule in aws_vpc_security_group_egress_rule.out : name => "${rule.security_group_id} > ${rule.referenced_security_group_id}:${rule.from_port}-${rule.to_port}" } == {
      alb_to_api      = "sg-alb > sg-api:8000-8000"
      api_to_alb      = "sg-api > sg-alb:8080-8080"
      alb_to_detector = "sg-alb > sg-detector:8080-8080"
    }
    error_message = "The same ways from the other side: the load balancer may open connections only to the two services."
  }
}
