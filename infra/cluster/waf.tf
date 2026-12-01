resource "aws_wafv2_web_acl" "alb" {
  name  = "eks_alb_waf"
  scope = "REGIONAL"

  default_action {
    allow {}
  }
  rule {
    name     = "block-lab-header"
    priority = 1
    action {
      block {}
    }
    statement {
      byte_match_statement {
        field_to_match {
          single_header {
            name = "x-lab-block"
          }
        }
        positional_constraint = "EXACTLY"
        search_string         = "1"

        text_transformation {
          priority = 0
          type     = "NONE"
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "block-lab-header"
      sampled_requests_enabled   = false
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = false
    metric_name                = "block-lab-header"
    sampled_requests_enabled   = false
  }

}


resource "aws_wafv2_web_acl_association" "alb_waf_association" {
  resource_arn = aws_lb.edge.arn
  web_acl_arn  = aws_wafv2_web_acl.alb.arn
}
