# =============================================================================
# The values of the chart platforma-backend
# =============================================================================
# This file builds the chart values from the two object inputs. Each key of
# an input has the path of its chart value, in snake_case. The chart uses
# camelCase. Thus each line below gives one chart value its source.
#
# Null values: Helm deletes the chart default of a key that has a null value.
# A key that is left out keeps the chart default. Most keys have a default in
# inputs/variables.tf, so they are never null. The code gives them unchanged.
#
# Rule for a new key. Look at the type of the key in inputs/variables.tf:
#   - optional(<type>, <default>): the key is never null. Give it unchanged.
#   - optional(<type>) without a default: the key can be null. Leave it out
#     when it is null, else Helm deletes the chart default.
# Terraform has no user functions. To leave out the null values of an object,
# the code uses this pattern:
#   { for k, v in { a = ..., b = ... } : k => v if v != null }
# =============================================================================

# The repository of the backend image, in this order:
#   1. backend_service.backend.image.repository, when the administrator sets it;
#   2. the cache of the backend image in the cloud (infrastructure.registries),
#      when it is not empty;
#   3. the image of the Platforma release.
locals {
  default_backend_image_repository = "quay.io/milaboratories/platforma"
  backend_image_repository = coalesce(
    local.backend_service.backend.image.repository,
    local.infrastructure.registries.backend_image_repository,
    local.default_backend_image_repository,
  )
}

locals {
  infrastructure  = module.inputs.infrastructure
  backend_service = module.inputs.backend_service

  # ---------------------------------------------------------------------------
  # Network
  # ---------------------------------------------------------------------------
  # Each entry point has a host and exactly one of gateway and ingress
  # (inputs/variables.tf checks it). The code writes only the one that is set,
  # and changes the snake_case keys to the camelCase keys of the chart.
  entry_points = [
    for ep in local.infrastructure.network.entry_points : merge(
      { host = ep.host },
      ep.gateway == null ? {} : {
        gateway = {
          name           = ep.gateway.name
          namespace      = ep.gateway.namespace
          sectionName    = ep.gateway.section_name
          implementation = ep.gateway.implementation
          annotations    = ep.gateway.annotations
        }
      },
      ep.ingress == null ? {} : {
        ingress = {
          className   = ep.ingress.class_name
          annotations = ep.ingress.annotations
          tlsSecret   = { name = ep.ingress.tls_secret.name }
        }
      },
    )
  ]

  # ---------------------------------------------------------------------------
  # Storage: the primary storage and the data libraries
  # ---------------------------------------------------------------------------
  # The primary storage and each data library use the same s3 and gcs keys.
  # Thus the code changes the keys of all of them in one step.
  # The key "primary" is the primary storage. The key "library-<id>" is a data
  # library. The validation in inputs/variables.tf makes each id unique.
  storage_sources = merge(
    { primary = local.infrastructure.primary_storage },
    { for l in local.backend_service.data_libraries : "library-${l.id}" => l },
  )

  # Only the storage type that is set goes to the chart. The chart default of
  # the other type has an empty bucket, so the chart does not use it.
  # A data library without an s3 secret uses the cloud identity of the
  # backend. The type of the primary storage gives the secret a default, so
  # it is never null. Empty Secret names there tell the backend to use its
  # cloud identity.
  storage_values = {
    for key, s in local.storage_sources : key => merge(
      s.s3 == null ? {} : {
        s3 = merge(
          {
            bucket              = s.s3.bucket
            region              = s.s3.region
            prefix              = s.s3.prefix
            endpoint            = s.s3.endpoint
            externalEndpoint    = s.s3.external_endpoint
            dataIntegrityChecks = s.s3.data_integrity_checks
          },
          s.s3.secret == null ? {} : {
            secret = {
              accessKey = { name = s.s3.secret.access_key.name, key = s.s3.secret.access_key.key }
              secretKey = { name = s.s3.secret.secret_key.name, key = s.s3.secret.secret_key.key }
            }
          },
        )
      },
      s.gcs == null ? {} : {
        gcs = {
          bucket         = s.gcs.bucket
          projectID      = s.gcs.project_id
          prefix         = s.gcs.prefix
          serviceAccount = s.gcs.service_account
        }
      },
    )
  }

  primary_storage = local.storage_values.primary

  # A data library is a storage with an id and a name, or a
  # PersistentVolumeClaim (pvc) in the namespace.
  data_libraries = [
    for l in local.backend_service.data_libraries : merge(
      { id = l.id, name = l.name },
      local.storage_values["library-${l.id}"],
      l.pvc == null ? {} : {
        pvc = {
          existingClaim = l.pvc.existing_claim
          subPath       = l.pvc.sub_path
        }
      },
    )
  ]

  # ---------------------------------------------------------------------------
  # Sign-in providers
  # ---------------------------------------------------------------------------
  # Some chart names are not the plain camelCase of the input names: userDN,
  # bindDN, baseDN, groupBaseDN, startTLS, insecureTLS and trustedCA.
  # A provider key that is not set is null. The code leaves it out at each
  # level, so that the chart default applies.
  auth_providers = [
    for p in local.backend_service.auth.providers : {
      for k, v in {
        name        = p.name
        title       = p.title
        description = p.description
        sso = p.sso == null ? null : {
          for k2, v2 in {
            issuer             = p.sso.issuer
            clientID           = p.sso.client_id
            clientSecret       = p.sso.client_secret
            scopes             = p.sso.scopes
            userIDClaim        = p.sso.user_id_claim
            redirectPorts      = p.sso.redirect_ports
            resource           = p.sso.resource
            prompt             = p.sso.prompt
            accessType         = p.sso.access_type
            subjectTokenSource = p.sso.subject_token_source
            jwtAlgorithms      = p.sso.jwt_algorithms
          } : k2 => v2 if v2 != null
        }
        google = p.google == null ? null : {
          for k2, v2 in {
            groupFetch = p.google.group_fetch
            apiTimeout = p.google.api_timeout
            apiRetries = p.google.api_retries
          } : k2 => v2 if v2 != null
        }
        ldap = p.ldap == null ? null : {
          for k2, v2 in {
            url          = p.ldap.url
            userDN       = p.ldap.user_dn
            bindDN       = p.ldap.bind_dn
            bindPassword = p.ldap.bind_password
            baseDN       = p.ldap.base_dn
            userFilter   = p.ldap.user_filter
            searchRules  = p.ldap.search_rules
            groupBaseDN  = p.ldap.group_base_dn
            startTLS     = p.ldap.start_tls
            insecureTLS  = p.ldap.insecure_tls
            trustedCA    = p.ldap.trusted_ca
            clientCert   = p.ldap.client_cert
          } : k2 => v2 if v2 != null
        }
        htpasswd = p.htpasswd
        map = p.map == null ? null : {
          for k2, v2 in {
            login       = p.map.login
            email       = p.map.email
            displayName = p.map.display_name
            fullName    = p.map.full_name
            groups      = p.map.groups
          } : k2 => v2 if v2 != null
        }
        mapFields            = p.map_fields
        lookUpAttr           = p.look_up_attr
        trustUnverifiedEmail = p.trust_unverified_email
        createUsers          = p.create_users
        adminUsers           = p.admin_users
        roles = p.roles == null ? null : {
          for k2, v2 in {
            groups       = p.roles.groups
            groupRegexps = p.roles.group_regexps
            attrRegexps  = p.roles.attr_regexps
          } : k2 => v2 if v2 != null
        }
      } : k => v if v != null
    }
  ]

  # ---------------------------------------------------------------------------
  # Placement of the backend pod
  # ---------------------------------------------------------------------------
  # The Kubernetes tolerations, unchanged, without their null fields.
  # null (no tolerations in the input) stays null: the chart then uses its
  # default, the pool `backend`.
  backend_tolerations = local.infrastructure.backend.tolerations == null ? null : [
    for t in local.infrastructure.backend.tolerations : { for k, v in t : k => v if v != null }
  ]

  # ---------------------------------------------------------------------------
  # The chart values
  # ---------------------------------------------------------------------------
  # To add a key, see "Rule for a new key" at the top of this file.
  chart_values = {
    debug = local.backend_service.debug

    runAs = {
      user  = local.infrastructure.run_as.user
      group = local.infrastructure.run_as.group
    }

    jobs = {
      clusterQueues = {
        ui = {
          name          = local.infrastructure.jobs.cluster_queues.ui.name
          priorityClass = local.infrastructure.jobs.cluster_queues.ui.priority_class
        }
        batch = {
          name = local.infrastructure.jobs.cluster_queues.batch.name
          priorityClasses = {
            low    = local.infrastructure.jobs.cluster_queues.batch.priority_classes.low
            normal = local.infrastructure.jobs.cluster_queues.batch.priority_classes.normal
            high   = local.infrastructure.jobs.cluster_queues.batch.priority_classes.high
          }
        }
      }
      scheduling = {
        maxAttempts      = local.backend_service.jobs.scheduling.max_attempts
        warmupTimeout    = local.backend_service.jobs.scheduling.warmup_timeout
        gpuTimeout       = local.backend_service.jobs.scheduling.gpu_timeout
        defaultTimeLimit = local.backend_service.jobs.scheduling.default_time_limit
      }
      secrets         = { name = local.backend_service.jobs.secrets.name }
      queueStatistics = local.infrastructure.jobs.queue_statistics
      maxRequest = {
        cpu    = local.infrastructure.jobs.max_request.cpu
        memory = local.infrastructure.jobs.max_request.memory
        # The GPU keys that are set. {} means: the cluster has no GPU jobs.
        gpu = { for k, v in local.infrastructure.jobs.max_request.gpu : k => v if v != null }
      }
      imagePullMaxRetries = local.backend_service.jobs.image_pull_max_retries
      image               = { pullSecrets = local.backend_service.jobs.image.pull_secrets }
      podAnnotations      = local.backend_service.jobs.pod_annotations
      serviceAccount = {
        create      = local.infrastructure.jobs.service_account.create
        name        = local.infrastructure.jobs.service_account.name
        annotations = local.infrastructure.jobs.service_account.annotations
      }
    }

    registries = {
      defaultDockerRegistry   = local.infrastructure.registries.default_docker_registry
      trustedDockerRegistries = local.infrastructure.registries.trusted_docker_registries
      assetsRegistryURL       = local.infrastructure.registries.assets_registry_url
    }

    network = {
      entryPoints           = local.entry_points
      backendSecurityPolicy = local.infrastructure.network.backend_security_policy
      # app_protocol can be null: the chart then selects the protocol.
      service = { for k, v in {
        annotations = local.backend_service.network.service.annotations
        appProtocol = local.backend_service.network.service.app_protocol
      } : k => v if v != null }
      tls = {
        enabled = local.backend_service.network.tls.enabled
        secret  = { name = local.backend_service.network.tls.secret.name }
      }
    }

    caBundle = {
      configMap = {
        name = local.infrastructure.ca_bundle.config_map.name
        key  = local.infrastructure.ca_bundle.config_map.key
      }
      filePath = local.infrastructure.ca_bundle.file_path
    }

    secrets = {
      license = {
        name = local.backend_service.secrets.license.name
        key  = local.backend_service.secrets.license.key
      }
      masterSecret = {
        name = local.backend_service.secrets.master_secret.name
        key  = local.backend_service.secrets.master_secret.key
      }
    }

    # Each volume takes values from the two inputs. The infrastructure gives
    # the storage: the StorageClass and a PersistentVolume to bind to. The
    # administrator (backend_service) gives the size and the other settings of
    # the volume.
    volumes = {
      database = {
        storageClass = local.infrastructure.volumes.database.storage_class
        volumeName   = local.infrastructure.volumes.database.volume_name
        size         = local.backend_service.volumes.database.size
      }
      logs = {
        enabled      = local.backend_service.volumes.logs.enabled
        storageClass = local.infrastructure.volumes.logs.storage_class
        volumeName   = local.infrastructure.volumes.logs.volume_name
        size         = local.backend_service.volumes.logs.size
      }
      workspace = {
        storageClass  = local.infrastructure.volumes.workspace.storage_class
        volumeName    = local.infrastructure.volumes.workspace.volume_name
        size          = local.backend_service.volumes.workspace.size
        existingClaim = local.backend_service.volumes.workspace.existing_claim
        subPath       = local.backend_service.volumes.workspace.sub_path
      }
      scratch = {
        enabled      = local.infrastructure.volumes.scratch.enabled
        storageClass = local.infrastructure.volumes.scratch.storage_class
        minSize      = local.infrastructure.volumes.scratch.min_size
        maxSize      = local.infrastructure.volumes.scratch.max_size
      }
    }

    primaryStorage = local.primary_storage
    dataLibraries  = local.data_libraries

    backend = merge(
      {
        image = {
          repository  = local.backend_image_repository
          tag         = local.backend_service.backend.image.tag
          pullPolicy  = local.backend_service.backend.image.pull_policy
          pullSecrets = local.backend_service.backend.image.pull_secrets
        }
        affinity       = local.backend_service.backend.affinity
        podLabels      = local.backend_service.backend.pod_labels
        podAnnotations = local.backend_service.backend.pod_annotations
        # requests = limits: an explicit value, or the default (backend-resources.tf).
        resources = {
          requests = local.backend_resources.requests
          limits   = local.backend_resources.limits
        }
        serviceAccount = {
          create      = local.infrastructure.backend.service_account.create
          name        = local.infrastructure.backend.service_account.name
          annotations = local.infrastructure.backend.service_account.annotations
        }
      },
      # null: the key is left out, and the chart puts the pod on its pool
      # `backend`.
      { for k, v in {
        nodeSelector = local.infrastructure.backend.node_selector
        tolerations  = local.backend_tolerations
      } : k => v if v != null },
    )

    auth = {
      showUserListTo = local.backend_service.auth.show_user_list_to
      singleUser = {
        enabled = local.backend_service.auth.single_user.enabled
        token = {
          name = local.backend_service.auth.single_user.token.name
          key  = local.backend_service.auth.single_user.token.key
        }
      }
      providers       = local.auth_providers
      extensionFields = local.backend_service.auth.extension_fields
    }

    extraArgs = local.backend_service.extra_args

    env = {
      variables = local.backend_service.env.variables
      secretVariables = [
        for v in local.backend_service.env.secret_variables : {
          name   = v.name
          secret = { name = v.secret.name, key = v.secret.key }
        }
      ]
      configMapVariables = [
        for v in local.backend_service.env.config_map_variables : {
          name      = v.name
          configMap = { name = v.config_map.name, key = v.config_map.key }
        }
      ]
    }

    logging = {
      rotation = {
        size  = local.backend_service.logging.rotation.size
        count = local.backend_service.logging.rotation.count
      }
      treeChangelog = {
        enabled    = local.backend_service.logging.tree_changelog.enabled
        maxSize    = local.backend_service.logging.tree_changelog.max_size
        maxBackups = local.backend_service.logging.tree_changelog.max_backups
      }
    }

    cleanup = {
      appWrappers = {
        enabled  = local.backend_service.cleanup.app_wrappers.enabled
        schedule = local.backend_service.cleanup.app_wrappers.schedule
        maxAge   = local.backend_service.cleanup.app_wrappers.max_age
        image = {
          repository  = local.backend_service.cleanup.app_wrappers.image.repository
          tag         = local.backend_service.cleanup.app_wrappers.image.tag
          pullPolicy  = local.backend_service.cleanup.app_wrappers.image.pull_policy
          pullSecrets = local.backend_service.cleanup.app_wrappers.image.pull_secrets
        }
      }
    }

    # At install and upgrade, the chart checks that each Secret that the
    # values name exists and has its key. The module always keeps these checks
    # on. Thus the input has no key for them.
    validation = {
      checkSecrets = true
    }
  }

  chart_values_yaml = yamlencode(local.chart_values)
}
