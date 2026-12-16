mock_provider "cloudflare" {
  # Rulesets check that zone_id looks like a real one.
  mock_resource "cloudflare_zone" {
    defaults = { id = "0123456789abcdef0123456789abcdef" }
  }
}

run "saml_sign_in" {
  command = apply
  variables {
    config_file = "fixtures/saml.yaml"
  }

  assert {
    condition     = length(module.cloudflare.access_group_ids) == 3
    error_message = "Every Cloudflare role gets an Access group that checks the SAML groups attribute."
  }
  assert {
    condition     = module.cloudflare.access_portal_aud != null
    error_message = "The portal app is created with its SAML policy."
  }
  assert {
    condition     = module.cloudflare.saml_app.acs_url == "https://testco.cloudflareaccess.com/cdn-cgi/access/callback"
    error_message = "The stack outputs what the Google SAML app needs."
  }
}

run "oauth_sign_in" {
  command = apply
  variables {
    config_file = "fixtures/oauth.yaml"
  }

  assert {
    condition     = length(module.cloudflare.access_group_ids) == 3 && module.cloudflare.access_portal_aud != null
    error_message = "OAuth sign-in still builds the Access groups and the portal."
  }
}

# A host's DNS record must not depend on an unknown zone ID for its count.
run "site_with_host" {
  command = apply
  variables {
    config_file = "fixtures/site.yaml"
  }

  assert {
    condition     = module.pages.projects["web"] == "test-web" && module.pages.urls["web"] == "https://web.test.example"
    error_message = "The site's Pages project and custom host are created."
  }
  assert {
    condition     = length(module.cloudflare.access_group_ids) == 0
    error_message = "Without a Google sign-in, Zero Trust stays off."
  }
}

# Internal and external apps on one tunnel, plus the Orchard controller, on a
# Free zone with SAML sign-in.
run "tunnel_apps" {
  command = apply
  variables {
    config_file = "fixtures/tunnels.yaml"
  }

  assert {
    condition     = length(module.tunnels.tunnel_ids) == 1 && module.tunnels.urls["grafana"] == "https://grafana.test.example"
    error_message = "One tunnel, and every app gets its address."
  }
  assert {
    condition     = join(",", sort(keys(module.tunnels.access_auds))) == "grafana,orchard"
    error_message = "Internal apps, Orchard included, get an Access app; external ones don't."
  }
  assert {
    condition     = contains(keys(module.cloudflare.access_group_ids), "team-ops") && contains(keys(module.cloudflare.access_group_ids), "team-admin")
    error_message = "Teams a tunnel app allows get an Access group."
  }
  assert {
    condition     = length(module.tunnels.routes["office"]) == 5
    error_message = "Four apps on the tunnel, then the 404 catch-all."
  }
  assert {
    condition     = module.tunnels.routes["office"][4].service == "http_status:404"
    error_message = "Anything not routed gets a 404."
  }
  assert {
    condition     = join(",", [for r in module.tunnels.routes["office"] : r.hostname if r.access]) == "grafana.test.example,orchard.test.example"
    error_message = "cloudflared checks the Access token of every internal app."
  }
  assert {
    condition     = !module.tunnels.secret_in_state
    error_message = "The tunnel secret stays with Cloudflare, out of state."
  }
  assert {
    condition     = module.cloudflare.rate_limit_rules == 1 && !module.cloudflare.managed_waf
    error_message = "A Free zone gets the zone-wide rate limit and no paid managed ruleset."
  }
  assert {
    condition     = module.tunnels.health_alert
    error_message = "A connected tunnel pages ops and admin on health changes."
  }
}

run "tunnel_apps_pro" {
  command = apply
  variables {
    config_file = "fixtures/tunnels-pro.yaml"
  }

  assert {
    condition     = module.cloudflare.rate_limit_rules == 2 && module.cloudflare.managed_waf
    error_message = "Pro gets two rate limit rules and the managed ruleset."
  }
  assert {
    condition     = length(module.tunnels.access_auds) == 0 && !module.tunnels.health_alert
    error_message = "External apps need no Access, and an unconnected tunnel doesn't page."
  }
}
