// Test data: the AWS platform's role catalogue and behaviours, as the app reads them.
//
// Copied from SovereignWebsite/Site__Platform__AWS at 6be8db6 (work/iam.aws.a): docs/iam/roles/catalogue.json
// (each role's id, name, risk, role_name, duration_seconds and stored only) and docs/iam/behaviours/behaviours.json
// (each behaviour's id, name, inputs and steps). For development only: the v3.1 catalogue is on hold while
// iam.aws.a revises it, and the app pins the real one when a.conductor.aws names the commit. No account id is in it.

enum AWSPlatformFixture {
    static let catalogue = #"""
{
 "roles": [
  {
   "id": "read-billing",
   "name": "See costs",
   "risk": "look",
   "role_name": "sws-aws-platform-read-billing",
   "duration_seconds": 3600,
   "stored": "sealed store, for the hour"
  },
  {
   "id": "read-s3-list",
   "name": "List buckets and files",
   "risk": "look",
   "role_name": "sws-aws-platform-read-s3-list",
   "duration_seconds": 3600,
   "stored": "sealed store, for the hour"
  },
  {
   "id": "read-s3-objects",
   "name": "Open files in S3",
   "risk": "look-sensitive",
   "role_name": "sws-aws-platform-read-s3-objects",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "read-lambda",
   "name": "See Lambda functions",
   "risk": "look-sensitive",
   "role_name": "sws-aws-platform-read-lambda",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "read-cloudfront",
   "name": "See CloudFront distributions",
   "risk": "look-sensitive",
   "role_name": "sws-aws-platform-read-cloudfront",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "read-dns",
   "name": "See DNS zones and records",
   "risk": "look",
   "role_name": "sws-aws-platform-read-dns",
   "duration_seconds": 3600,
   "stored": "sealed store, for the hour"
  },
  {
   "id": "read-stacks",
   "name": "See CloudFormation stacks",
   "risk": "look",
   "role_name": "sws-aws-platform-read-stacks",
   "duration_seconds": 3600,
   "stored": "sealed store, for the hour"
  },
  {
   "id": "read-iam",
   "name": "See roles and their permissions",
   "risk": "look",
   "role_name": "sws-aws-platform-read-iam",
   "duration_seconds": 3600,
   "stored": "sealed store, for the hour"
  },
  {
   "id": "read-activity",
   "name": "See recent activity",
   "risk": "look-sensitive",
   "role_name": "sws-aws-platform-read-activity",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "read-logs",
   "name": "Read CloudWatch logs",
   "risk": "look-sensitive",
   "role_name": "sws-aws-platform-read-logs",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "dns-edit-records",
   "name": "Edit DNS records",
   "risk": "change-wide",
   "role_name": "sws-aws-platform-dns-edit-records",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "dns-create-zone",
   "name": "Create a DNS zone",
   "risk": "change",
   "role_name": "sws-aws-platform-dns-create-zone",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "s3-set-cors",
   "name": "Let a bucket answer this site",
   "risk": "change",
   "role_name": "sws-aws-platform-s3-set-cors",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "s3-publish",
   "name": "Publish files to a bucket",
   "risk": "change-wide",
   "role_name": "sws-aws-platform-s3-publish"
  },
  {
   "id": "lambda-deploy",
   "name": "Deploy a Lambda function",
   "risk": "change-wide",
   "role_name": "sws-aws-platform-lambda-deploy"
  },
  {
   "id": "lambda-invoke",
   "name": "Run a Lambda function",
   "risk": "change-wide",
   "role_name": "sws-aws-platform-lambda-invoke"
  },
  {
   "id": "cloudfront-invalidate",
   "name": "Clear a CloudFront cache",
   "risk": "change",
   "role_name": "sws-aws-platform-cloudfront-invalidate"
  },
  {
   "id": "stack-update",
   "name": "Update this platform's stack",
   "risk": "change-wide",
   "role_name": "sws-aws-platform-stack-update"
  },
  {
   "id": "roles-admin",
   "name": "Change what the roles can do",
   "risk": "admin",
   "role_name": "sws-aws-platform-roles-admin",
   "duration_seconds": 900,
   "stored": "never"
  },
  {
   "id": "cfn-roles",
   "name": "CloudFormation's hands for roles-admin",
   "risk": "admin",
   "role_name": "sws-aws-platform-cfn-roles",
   "duration_seconds": 3600,
   "stored": "never (not assumed by the page)"
  }
 ]
}
"""#

    static let behaviours = #"""
{
 "behaviours": [
  {
   "id": "read-bill",
   "name": "Read my bill",
   "inputs": [],
   "steps": [
    {
     "n": 1,
     "why": "Costs by service and the month-end forecast, and each budget",
     "role": "read-billing",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "ce:GetCostAndUsage",
        "ce:GetCostForecast",
        "ce:GetDimensionValues"
       ],
       "resource": "*"
      },
      {
       "actions": [
        "budgets:ViewBudget"
       ],
       "resource": "arn:aws:budgets::<account>:budget/*"
      }
     ]
    }
   ]
  },
  {
   "id": "read-dns",
   "name": "Read my DNS",
   "inputs": [
    "zone"
   ],
   "steps": [
    {
     "n": 1,
     "why": "Which zones exist",
     "role": "read-dns",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "route53:ListHostedZones"
       ],
       "resource": "*"
      }
     ]
    },
    {
     "n": 2,
     "why": "The records of the zone the owner opened",
     "role": "read-dns",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "route53:GetHostedZone",
        "route53:ListResourceRecordSets"
       ],
       "resource": "arn:aws:route53:::hostedzone/<zone>"
      }
     ]
    }
   ]
  },
  {
   "id": "edit-record",
   "name": "Point a name at a site",
   "inputs": [
    "zone",
    "name",
    "type",
    "action"
   ],
   "steps": [
    {
     "n": 1,
     "why": "The record as it is now, for the plan's diff",
     "role": "read-dns",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "route53:ListResourceRecordSets"
       ],
       "resource": "arn:aws:route53:::hostedzone/<zone>"
      }
     ]
    },
    {
     "n": 2,
     "why": "The one change the owner approved",
     "role": "dns-edit-records",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "route53:ChangeResourceRecordSets"
       ],
       "resource": "arn:aws:route53:::hostedzone/<zone>",
       "conditions": {
        "ForAllValues:StringEquals": {
         "route53:ChangeResourceRecordSetsNormalizedRecordNames": [
          "<name>"
         ],
         "route53:ChangeResourceRecordSetsRecordTypes": [
          "<type>"
         ],
         "route53:ChangeResourceRecordSetsActions": [
          "<action>"
         ]
        },
        "Null": {
         "route53:ChangeResourceRecordSetsNormalizedRecordNames": "false",
         "route53:ChangeResourceRecordSetsRecordTypes": "false",
         "route53:ChangeResourceRecordSetsActions": "false"
        }
       }
      },
      {
       "actions": [
        "route53:GetChange"
       ],
       "resource": "arn:aws:route53:::change/*"
      }
     ]
    },
    {
     "n": 3,
     "why": "What was actually done, from CloudTrail (management events can take minutes to appear)",
     "role": "read-activity",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "cloudtrail:LookupEvents"
       ],
       "resource": "*"
      }
     ]
    }
   ]
  },
  {
   "id": "set-cors",
   "name": "Let a bucket answer this site",
   "inputs": [
    "bucket"
   ],
   "steps": [
    {
     "n": 1,
     "why": "The rule as it is now, for the plan's diff",
     "role": "read-s3-list",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "s3:GetBucketCORS"
       ],
       "resource": "arn:aws:s3:::<bucket>"
      },
      {
       "actions": [
        "cloudformation:GetResource"
       ],
       "resource": "*"
      }
     ]
    },
    {
     "n": 2,
     "why": "The one CORS change the owner approved, through Cloud Control",
     "role": "s3-set-cors",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "s3:PutBucketCORS",
        "s3:GetBucket*",
        "s3:GetAccelerateConfiguration",
        "s3:GetAnalyticsConfiguration",
        "s3:GetEncryptionConfiguration",
        "s3:GetIntelligentTieringConfiguration",
        "s3:GetInventoryConfiguration",
        "s3:GetLifecycleConfiguration",
        "s3:GetMetricsConfiguration",
        "s3:GetReplicationConfiguration",
        "s3:ListBucket",
        "s3:ListTagsForResource"
       ],
       "resource": "arn:aws:s3:::<bucket>"
      },
      {
       "actions": [
        "cloudformation:GetResource",
        "cloudformation:UpdateResource",
        "cloudformation:GetResourceRequestStatus"
       ],
       "resource": "*"
      }
     ]
    },
    {
     "n": 3,
     "why": "Read the rule back",
     "role": "read-s3-list",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "s3:GetBucketCORS"
       ],
       "resource": "arn:aws:s3:::<bucket>"
      }
     ]
    }
   ]
  },
  {
   "id": "change-role",
   "name": "Change what a role may do",
   "inputs": [
    "role",
    "changeset"
   ],
   "steps": [
    {
     "n": 1,
     "why": "The role's policy as it is now, for the plan's diff",
     "role": "read-iam",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "iam:GetRolePolicy",
        "iam:GetRole"
       ],
       "resource": "arn:aws:iam::<account>:role/sws-aws-platform-<role>"
      }
     ]
    },
    {
     "n": 2,
     "why": "The one change set the owner approved, run by CloudFormation as cfn-roles",
     "role": "roles-admin",
     "duration_seconds": 900,
     "acts_as": "cfn-roles",
     "demands": [
      {
       "actions": [
        "cloudformation:CreateChangeSet"
       ],
       "resource": "arn:aws:cloudformation:<region>:<account>:stack/sws-aws-platform/*",
       "conditions": {
        "StringEquals": {
         "cloudformation:ChangeSetName": "<changeset>",
         "cloudformation:RoleArn": "arn:aws:iam::<account>:role/sws-aws-platform-cfn-roles"
        },
        "ForAllValues:StringEquals": {
         "cloudformation:ResourceTypes": [
          "AWS::IAM::RolePolicy"
         ]
        },
        "Null": {
         "cloudformation:ResourceTypes": "false"
        }
       }
      },
      {
       "actions": [
        "cloudformation:DescribeChangeSet",
        "cloudformation:ExecuteChangeSet",
        "cloudformation:DeleteChangeSet"
       ],
       "resource": "arn:aws:cloudformation:<region>:<account>:stack/sws-aws-platform/*",
       "conditions": {
        "StringEquals": {
         "cloudformation:ChangeSetName": "<changeset>"
        }
       }
      },
      {
       "actions": [
        "cloudformation:DescribeStacks",
        "cloudformation:DescribeStackEvents"
       ],
       "resource": "arn:aws:cloudformation:<region>:<account>:stack/sws-aws-platform/*"
      },
      {
       "actions": [
        "iam:PassRole"
       ],
       "resource": "arn:aws:iam::<account>:role/sws-aws-platform-cfn-roles",
       "conditions": {
        "StringEquals": {
         "iam:PassedToService": "cloudformation.amazonaws.com"
        }
       }
      }
     ]
    },
    {
     "n": 3,
     "why": "Read the role's policy back",
     "role": "read-iam",
     "duration_seconds": 900,
     "demands": [
      {
       "actions": [
        "iam:GetRolePolicy"
       ],
       "resource": "arn:aws:iam::<account>:role/sws-aws-platform-<role>"
      }
     ]
    }
   ]
  }
 ]
}
"""#
}
