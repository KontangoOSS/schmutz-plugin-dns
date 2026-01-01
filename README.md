# schmutz-plugin-dns

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Woodpecker plugin](https://img.shields.io/badge/Woodpecker-plugin-1a1a2e.svg)](https://woodpecker-ci.org/docs/usage/plugins/creating-plugins)

Manage **Cloudflare DNS records** from your CI/CD pipelines — create, update,
delete, list, and idempotently `ensure` records. A small, stateless container
driven entirely by pipeline settings.

Built and maintained by the team at [Kontango](https://kontango.net). Part of the
[schmutz-plugins](https://github.com/KontangoOSS/schmutz-plugins) collection.

---

## Quick start

```yaml
steps:
  - name: dns
    image: ghcr.io/kontangooss/schmutz-plugin-dns:latest
    settings:
      action: ensure                 # create-or-update, idempotent
      zone_id: your-cloudflare-zone-id
      token:
        from_secret: cloudflare_token
      record_name: myapp             # -> myapp.<zone domain>
      record_type: A
      record_value: 203.0.113.10
      proxied: true
```

## Actions

| Action | Description |
|--------|-------------|
| `health` | Verify the API token and zone access |
| `create` | Create a record (no-op if it already exists) |
| `update` | Update an existing record (by `record_id` or `record_name`) |
| `delete` | Delete a record (by `record_id` or `record_name`) |
| `list` | List all records in the zone |
| `get` | Get one record by name |
| `ensure` | Create if missing, update if the value differs — **idempotent** |

## Settings

| Setting | Required | Default | Description |
|---------|----------|---------|-------------|
| `action` | yes | — | one of the actions above |
| `zone_id` | yes | — | Cloudflare zone ID |
| `token` | yes | — | Cloudflare API token with DNS edit permission (use `from_secret`) |
| `record_name` | — | — | record name; the zone domain is appended (`myapp` → `myapp.example.com`) |
| `record_type` | — | `A` | `A`, `AAAA`, `CNAME`, `TXT`, `MX`, `SRV` |
| `record_value` | — | — | the record's content (IP, hostname, …) |
| `record_ttl` | — | `1` | TTL in seconds (`1` = automatic) |
| `proxied` | — | `false` | route through the Cloudflare proxy (orange cloud) |
| `record_id` | — | — | Cloudflare record ID (for `update`/`delete`) |
| `comment` | — | `Managed by Woodpecker CI` | comment attached to the record |
| `dry_run` | — | `false` | log the intended change without making it |
| `skip_verify` | — | `false` | skip TLS verification |
| `debug` | — | `false` | verbose logging |

> [!NOTE]
> Wildcard records (`*`) are rejected by design — the plugin enforces explicit,
> per-service records so DNS stays auditable.

## Outputs

Written to `.env` for later steps to `source`:

| Variable | Actions | Description |
|----------|---------|-------------|
| `DNS_RECORD_ID` | create, get, ensure | the record's Cloudflare ID |
| `DNS_RECORD_FQDN` | create | the fully-qualified name |
| `DNS_RECORD_CREATED` / `_UPDATED` / `_DELETED` / `_CHANGED` | respective actions | what happened |
| `DNS_RECORD_COUNT` | list | number of records in the zone |
| `CF_ZONE_NAME` | health | the zone's domain |

## Requirements

- A **Cloudflare API token** with `Zone.DNS:Edit` on the target zone.
- The zone's **zone ID** (Cloudflare dashboard → your domain → Overview → API).

## License

MIT. See [LICENSE](LICENSE).

---

<p align="center">
  Built by the team at <a href="https://kontango.net">Kontango</a>
</p>
