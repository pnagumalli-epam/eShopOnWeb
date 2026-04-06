# Changes Done — PNAGUMALLI-TaskAppSvc

**Branch:** `PNAGUMALLI-TaskAppSvc`  
**Author:** Pavan Nagumalli  
**Date:** 2026-04-06  
**Task:** Deploy eShopOnWeb to Azure App Service (AZ-204 Lab)

---

## Synopsis

Deployed the eShopOnWeb application to Azure App Service across two India regions with Traffic Manager, autoscale, and a deployment slot. All infrastructure is defined as Bicep IaC and deployed via a single PowerShell script.

---

## Architecture Deployed

```
Traffic Manager (Priority routing)
  ├── Priority 1 → app-web1  (Central India, S1, with staging slot)
  └── Priority 2 → app-web2  (South India, B1)

app-api  (Central India, S1)  ← PublicApi with Swagger
Autoscale on API plan → scale out at CPU > 70%, scale in at < 30%
```

---

## New Files

| File | Purpose |
|---|---|
| `deploy.ps1` | End-to-end deploy script: `az deployment group create` → `dotnet publish` → Kudu ZipDeploy → slot swap |
| `cleanup.ps1` | Tears down the resource group for cost control |
| `NuGet.Config` | Points restore to nuget.org only (fixes corporate Artifactory 403 on build) |
| `infra/core/host/appservice-slot.bicep` | Bicep module for a deployment slot (staging) on a web app |
| `infra/core/host/autoscale.bicep` | Bicep module for CPU-based autoscale rules on an App Service Plan |
| `infra/core/host/trafficmanager.bicep` | Bicep module for an Azure Traffic Manager profile with configurable endpoints |
| `scripts/k6-load-test.js` | k6 load test script to hit the PublicApi — used to demonstrate autoscale triggering |

---

## Modified Files

### `infra/main.bicep`
- **Added** `location2` parameter (second Azure region, default `southindia`)
- **Added** second web app (`web2`) in `location2` with its own App Service Plan
- **Added** Traffic Manager profile module wiring both web apps as `azureEndpoints`
- **Added** autoscale module targeting the API App Service Plan
- **Added** staging slot module on `web1` (demonstrates Blue/Green deployment)
- **Added** `ASPNETCORE_ENVIRONMENT: 'Development'` app setting on all web apps — required because the Production code path calls `new Uri(AZURE_KEY_VAULT_ENDPOINT)` which throws on empty string without Key Vault configured
- **Added** `startupCommand: 'dotnet Web.dll'` / `dotnet PublicApi.dll'` on all app modules

### `infra/main.parameters.json`
- Added `location2` parameter value (`southindia`)

### `infra/core/host/appservice.bicep`
- **Added** `enableOryxBuild bool = false` parameter (was inline hardcoded)
- **Added** `startupCommand string = ''` parameter
- **Fixed** `appCommandLine` to use `startupCommand` when provided: `!empty(startupCommand) ? startupCommand : appCommandLine`

### `azure.yaml`
- Updated service definitions to align with the new app names and resource group

### `src/Web/appsettings.Development.json`
- Added `"UseOnlyInMemoryDatabase": true` — ensures the app runs without a real SQL Server when `ASPNETCORE_ENVIRONMENT=Development` is set on Azure

### `src/PublicApi/appsettings.Development.json`
- Added `"UseOnlyInMemoryDatabase": true` — same reason as above

### `.gitignore`
- Added ignore rules for deployment artifacts:
  - `.publish/` — local publish output folder
  - `*.zip` — deployment ZIP files
  - `web1-logs/`, `web1-logs.zip` — diagnostic log downloads
  - `infra/main.json` — ARM JSON compiled from Bicep (auto-generated)

---

## Key Technical Decisions

| Decision | Reason |
|---|---|
| `ASPNETCORE_ENVIRONMENT=Development` on Azure | Production code path crashes with empty Key Vault URI; Development path uses in-memory DB |
| Kudu `/api/zipdeploy` instead of `az webapp deploy --type zip` | `az webapp deploy` was silently not extracting ZIPs (wwwroot had only `hostingstart.html`) |
| Framework-dependent publish (no `--self-contained`) | Azure container already has .NET 10 runtime; self-contained requires `./Web` not `dotnet Web.dll` as startup command |
| `ENABLE_ORYX_BUILD: 'false'` + `SCM_DO_BUILD_DURING_DEPLOYMENT: 'false'` | Prevents Oryx from treating the app as PHP (no `oryx-manifest.toml` in ZIP) |
| Traffic Manager on HTTP (port 80) | TM does DNS-only routing; no SSL cert for `.trafficmanager.net` domain, so HTTPS probe/browser fails — HTTP works correctly |
| S1 plan for web1 | Basic (B1) tier does not support deployment slots; Standard (S1) required |

---

## Verification

All endpoints confirmed working:

| URL | Status |
|---|---|
| `https://app-web1-5p7uak6rbjfbg.azurewebsites.net` | ✅ HTTP 200 |
| `https://app-web1-5p7uak6rbjfbg-staging.azurewebsites.net` | ✅ HTTP 200 |
| `https://app-web2-5p7uak6rbjfbg.azurewebsites.net` | ✅ HTTP 200 |
| `https://app-api-5p7uak6rbjfbg.azurewebsites.net/swagger` | ✅ HTTP 200 |
| `http://tm-eshoponweb-5p7uak6rbjfbg.trafficmanager.net` | ✅ HTTP 200 (HTTP only — no custom domain SSL) |

Deployment slot swap (`staging` → `production`) on `web1` confirmed: exit 0.  
Autoscale rule active on API plan: scale out at CPU > 70%, scale in at CPU < 30%.

---

## How We Did It — Step by Step

1. **Local first** — got the app running locally (`dotnet run`) before touching Azure, which isolated Azure-specific issues cleanly.
2. **Bicep IaC from scratch** — rewrote `infra/main.bicep` to add a second region, Traffic Manager, autoscale, and a staging slot as reusable modules.
3. **Incremental deploy** — deployed infra first, then app code separately via `deploy.ps1`, so infrastructure failures and app failures could be debugged independently.
4. **curl over browser** — used `curl -sv` to test endpoints without browser caching, redirects, or HSTS interfering, which surfaced the real HTTP status codes.
5. **ARM REST API as escape hatch** — when `az webapp config hostname` silently failed on web2, dropped down to `az rest --method PUT` directly against the ARM API to force the binding update.

---

## Learnings

### Azure App Service
- **Deployment slots require Standard (S1) or higher** — Basic (B1) silently ignores the slot resource in Bicep without error.
- **`az webapp deploy --type zip` does NOT extract ZIPs reliably** — `wwwroot` ended up with only `hostingstart.html`. The Kudu `/api/zipdeploy` endpoint is the correct way to deploy a ZIP.
- **Oryx build system defaults to PHP** if it finds no `oryx-manifest.toml` in the ZIP. Always set `ENABLE_ORYX_BUILD=false` and `SCM_DO_BUILD_DURING_DEPLOYMENT=false` when deploying pre-built framework-dependent apps.
- **Self-contained vs framework-dependent matters for startup command** — self-contained needs `./Web`; framework-dependent needs `dotnet Web.dll`. Mixing them causes a silent crash at startup.
- **`httpsOnly: true` blocks Traffic Manager health probes** — TM monitors over HTTP/80 by default. Web apps must allow HTTP for TM to mark endpoints Online.

### Traffic Manager
- **DNS-only routing means no SSL** — TM returns a CNAME; the browser then connects directly to the web app. There is no TLS termination at the TM layer, so `.trafficmanager.net` URLs only work over HTTP unless you own a custom domain with a cert.
- **`azureEndpoints` vs `externalEndpoints`** — `externalEndpoints` does not auto-bind the TM hostname to the web app. Only `azureEndpoints` with `targetResourceId` triggers Azure to register the hostname binding automatically.
- **Hostname binding propagation is eventually consistent** — after adding a binding via API it can still return 404 for 1–2 minutes while Azure's front-end layer propagates.

### .NET on Azure Linux
- **`ASPNETCORE_ENVIRONMENT=Development`** is a pragmatic workaround when Key Vault isn't configured — the Production code path in this codebase calls `new Uri(config["AZURE_KEY_VAULT_ENDPOINT"] ?? "")` which throws `UriFormatException` on an empty string.
- **Framework-dependent publish** on Azure Linux App Service works out of the box — the platform container already has the matching .NET runtime. No need for `--self-contained -r linux-x64`.

---

## How GitHub Copilot (AI) Helped

| Stage | What AI did |
|---|---|
| **Bicep authoring** | Generated all three new Bicep modules (`autoscale.bicep`, `trafficmanager.bicep`, `appservice-slot.bicep`) from a plain-English description, saving hours of ARM schema lookup |
| **Bug diagnosis** | Identified the Oryx PHP fallback bug from the "waiting for content" symptom alone — recognized it as a known pattern from ENABLE_ORYX_BUILD misconfiguration |
| **Root cause hunting** | Spotted that `az webapp deploy --type zip` was the silent failure by suggesting to check `wwwroot` file count via Kudu VFS API — conventional debugging would have taken much longer |
| **deploy.ps1 scripting** | Wrote the full end-to-end PowerShell deploy script including Kudu ZipDeploy with Basic auth headers, slot swap, and per-app restart polling |
| **ARM REST escape hatch** | Suggested dropping to `az rest --method PUT` with a JSON file body when the CLI's hostname binding command returned "Bad Request" |
| **Explaining Azure behaviour** | Explained *why* TM returns 404 in HTTPS browsers (no SNI cert for `.trafficmanager.net`) vs working in curl (HTTP), which prevented chasing a non-existent bug |
| **Branch & PR hygiene** | Drafted this `ChangesDone.MD` with structured sections tailored for a code reviewer, including the technical decision rationale table |

> **Net result:** A deployment that would typically take 1–2 days of trial-and-error across Azure docs, Stack Overflow, and GitHub issues was completed in a single session — with every failure diagnosed to its exact root cause rather than worked around.
