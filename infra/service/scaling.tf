# From 3 tasks, one per zone, to 6. Created only when autoscaling_enabled is set, after the first migration.

locals {
  scaled_services = toset(var.autoscaling_enabled ? ["api", "detector"] : [])
}

resource "aws_appautoscaling_target" "main" {
  for_each = local.scaled_services

  service_namespace  = "ecs"
  resource_id        = "service/${aws_ecs_cluster.main.name}/${each.key}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = 3
  max_capacity       = 6

  depends_on = [aws_ecs_service.api, aws_ecs_service.detector]
}

resource "aws_appautoscaling_policy" "main" {
  for_each = local.scaled_services

  name               = "${var.name_prefix}-${each.key}"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.main[each.key].service_namespace
  resource_id        = aws_appautoscaling_target.main[each.key].resource_id
  scalable_dimension = aws_appautoscaling_target.main[each.key].scalable_dimension

  # Percent of the processor, on average over the tasks. The api passed half an hour at 59.6 % (docs/load_test.md); 600
  # requests a minute, the target before, came about 9 times too early. The detector's 60 is a guess: its work is plain
  # CPU work. Under load a new api task needs its whole processor for the first minutes, so a rollout can add tasks that
  # nobody needs: at most three, because the limit stays 6.
  target_tracking_scaling_policy_configuration {
    target_value = 60

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}
