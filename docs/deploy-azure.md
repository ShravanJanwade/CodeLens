# Deploying CodeLens to Azure Container Apps

CodeLens runs as one container on Azure Container Apps. It sleeps when nobody
is using it and wakes on the next visit, which keeps a year of hosting well
inside the $100 Azure for Students credit, shared with FluxDB.

- **Sleeps when nobody is using it.** Zero replicas cost nothing, and the next
  visit starts it again. The environment is an
  [express](https://learn.microsoft.com/en-us/azure/container-apps/express-overview)
  one: it stops the app about five minutes after the last request, and wakes it
  in a few seconds.
- **Starts fast.** The API is compiled into one bundle when the image is built,
  and the demo is seeded in a single transaction, so the server answers about a
  second after its container starts. CI starts the image on half a core, as Azure
  does, prints the time and fails when it passes 15 seconds.
- **Keeps its data.** SQLite stays on the container's local disk, where it is
  fast and safe, and `deploy/azure/persist-sqlite.sh` copies it to Azure Blob
  Storage every minute when something changed and again on every stop. The next
  start restores the newest copy.
- **Deploys itself.** Every push to `master` builds the image, publishes it to
  GitHub Container Registry and updates the app.

## What it costs

| Resource | Why | Cost |
| --- | --- | --- |
| Container Apps environment `cae-portfolio` | Shared with FluxDB. No dedicated plan and no Log Analytics workspace. | $0 |
| Container app `codelens` (0.5 vCPU, 1 GiB) | Billed per second, only while running. | $0 for the first ~100 running hours a month (free grant), then about $0.05/hour |
| Storage account, container `codelens-data` | Database snapshots. Billed for the few MB used. | a few cents a month |
| GitHub Container Registry | Holds the image. Free for public images. | $0 (Azure Container Registry would be ~$5/month) |
| Managed identity, budget alert | Deploy sign-in and spend emails. | $0 |

The monthly free grant (180,000 vCPU-seconds and 360,000 GiB-seconds per
subscription) is shared by both apps. A few visits a day keeps both inside it;
even both apps awake eight hours every day would cost roughly $4–14 a month.
Running both around the clock would be about $16 a month while idle and $50
while busy, which is why nothing here is always on. (Prices are East US list
prices and vary a little by region.)

`apps/web/public/robots.txt` asks search crawlers not to crawl the demo, since
every crawler visit would wake it.

## Step 1 — Get this on `master`

The deploy workflow only runs from `master`. Merge the pull request that added
`deploy/azure/` and `.github/workflows/deploy-azure.yml`.

## Step 2 — Run the setup script in Azure Cloud Shell

1. Sign in at <https://portal.azure.com> with the account that has Azure for
   Students, and open **Cloud Shell** (the `>_` icon in the top bar). Choose
   **Bash**. If it asks about storage, pick **No storage account required**.
2. Optional but convenient: run `gh auth login` and follow the prompts. The
   script then sets the GitHub variables and starts the first deploy itself.
3. Run:

   ```bash
   git clone https://github.com/ShravanJanwade/CodeLens.git
   bash CodeLens/deploy/azure/setup.sh
   ```

It takes about five minutes and is safe to run again. It creates (or reuses,
if you already ran the FluxDB one) the resource group `rg-portfolio`, the
environment, the storage account, the managed identity GitHub Actions signs in
as, and a monthly budget that emails you. The last lines print
the address CodeLens will have, of the form
`https://codelens.<random-name>.<region>.azurecontainerapps.io`.

Northeastern's Azure tenant refuses a resource group without three tags, so the
script puts them on everything it creates: `Owner` (your sign-in email),
`Cost Center` (`Azure for Students`, since the rule only checks that the tag
exists) and `IaC managed` (this repository). To use other values, prefix the
command, for example `TAG_COST_CENTER=12345 bash CodeLens/deploy/azure/setup.sh`.
If a policy asks for a tag the script doesn't set, add it with
`EXTRA_TAGS='Name=value'`, separating several with `;`.

## Step 3 — Repository variables

Skip this if the script said it set them. Otherwise open
**Settings → Secrets and variables → Actions → Variables** on the repository and
add the six values the script printed:

| Variable | Example |
| --- | --- |
| `AZURE_CLIENT_ID` | `00000000-0000-0000-0000-000000000000` |
| `AZURE_TENANT_ID` | `00000000-0000-0000-0000-000000000000` |
| `AZURE_SUBSCRIPTION_ID` | `00000000-0000-0000-0000-000000000000` |
| `AZURE_RESOURCE_GROUP` | `rg-portfolio` |
| `AZURE_CONTAINERAPPS_ENVIRONMENT` | `cae-portfolio` |
| `AZURE_TAGS` | `{"Owner":"you@northeastern.edu","Cost Center":"Azure for Students","IaC managed":"ShravanJanwade/CodeLens"}` |

None of these are secrets. GitHub Actions signs in with OpenID Connect, so no
Azure password or key is stored in GitHub.

## Step 4 — Deploy

Open **Actions → Deploy to Azure → Run workflow** (skip if the script started
it). The first run takes about ten minutes.

**The first run will probably stop at "Check that Azure can pull the image".**
New GitHub packages are private, and Azure pulls the image without credentials.
Open the link in the error (or **your profile → Packages → codelens → Package
settings**), choose **Change visibility → Public**, then **Re-run jobs**. This
is a one-time step.

The JWT secret and token-encryption key are generated on the first deploy and
kept in the container app, so later deploys reuse them.

## Step 5 — Check it

```bash
curl https://codelens.<your-domain>/health
```

Then open the address in a browser and go to `/demo`. After a quiet spell the
first load waits for Azure to wake the app: a few seconds in an express
environment, about half a minute in a standard one. `startup` in the answer above
says how much of that was the app's own start. To keep it awake for an interview,
and then let it sleep again:

```bash
az containerapp update -n codelens -g rg-portfolio --min-replicas 1
az containerapp update -n codelens -g rg-portfolio --min-replicas 0
```

Logs are streamed rather than stored (storing them in Log Analytics is billed
per GB). While the app is running:

```bash
az containerapp logs show -n codelens -g rg-portfolio --follow --tail 200
```

Lines starting with `[persist]` come from the snapshot wrapper, and `[startup]`
says how long each part of a start took.

## GitHub sign-in

GitHub only lets you create the OAuth app this needs in the browser. In Cloud
Shell, after `gh auth login`, run:

```bash
bash CodeLens/deploy/azure/github-signin.sh
```

It prints the homepage and callback URLs to enter at
<https://github.com/settings/applications/new> (callback
`https://codelens.<your-domain>/api/v1/auth/github/callback`), asks for the client
ID and secret in a hidden prompt, stores them as the `GH_OAUTH_*` secrets and
redeploys. Re-run it to switch to a new OAuth app or secret.

## Live example token

`/live` shows [northwind-commerce](https://github.com/ShravanJanwade/northwind-commerce),
a real repository whose GitHub Actions runs CodeLens reads when someone opens the
page. GitHub serves job logs only to authenticated requests, so give the app a
read-only token for that repository. In Cloud Shell, after `gh auth login`:

```bash
bash CodeLens/deploy/azure/live-example-token.sh
```

It prints the fine-grained token to create (one repository; Actions, Contents
and Deployments read-only), takes it in a hidden prompt, stores it as the
`GH_SYNC_TOKEN` secret and redeploys. Syncs happen only while someone is looking,
so the token does not keep the app awake. Without it the live example still
works from the runs' public annotations, with weaker evidence and GitHub's
anonymous limit of 60 requests an hour.

## Optional settings

Add these under **Settings → Secrets and variables → Actions**, then re-run the
workflow.

| Name | Kind | Effect |
| --- | --- | --- |
| `GH_OAUTH_CLIENT_ID`, `GH_OAUTH_CLIENT_SECRET` | secrets | Enable GitHub sign-in; `github-signin.sh` sets both (see above). |
| `GEMINI_API_KEY` | secret | Switches `AI_PROVIDER` from `demo` to `gemini`. |
| `GH_SYNC_TOKEN` | secret | Read-only token for the live example's Actions logs; `live-example-token.sh` sets it. |
| `GEMINI_MODEL` | variable | Model for Gemini, default `gemini-2.5-flash`. |
| `IDLE_SHUTDOWN_SECONDS` | variable | Idle time before scaling to zero in a standard environment, default `1800`, minimum `300`. An express one decides this itself. |
| `JWT_SECRET`, `TOKEN_ENCRYPTION_KEY` | secrets | Override the generated values, for example to keep Render's. |

GitHub secret names cannot start with `GITHUB_`, hence `GH_OAUTH_…`.

## Step 6 — Turn the Render service into a redirect

Resumes already sent out link to `codelens-96py.onrender.com`, and only Render
can answer that address. So rather than deleting the service, run
`deploy/render-redirect` on it: a few lines of Node that send every request to
the same path on Azure (`/demo` lands on the Azure `/demo`). On Render's free
plan it costs nothing. In the Render dashboard, open the **codelens** service:

1. **Disks**: delete `codelens-data`. Free instances can't have a disk, and it
   only held the Render copy of the database.
2. **Settings → Instance Type**: choose **Free**, which also ends the starter
   plan's billing.
3. **Settings → Build & Deploy**: set **Dockerfile Path** to
   `./deploy/render-redirect/Dockerfile` and **Docker Build Context Directory**
   to `./deploy/render-redirect`. Optionally set **Build Filters → Included
   Paths** to `deploy/render-redirect/**`, so other pushes don't rebuild it.
4. **Environment**: add `REDIRECT_TO` with the Azure origin,
   `https://codelens.<your-domain>`, and nothing after it. The old variables can
   stay or go.
5. **Manual Deploy → Deploy latest commit**, then open
   <https://codelens-96py.onrender.com/demo>; it should land on the Azure demo.

Render's free plan sleeps after 15 idle minutes, so an old link can take up to a
minute before it forwards. Browsers remember the redirect for a day. Don't run a
Blueprint sync from `render.yaml` afterwards: it still describes the full app
and would put it back.

## Moving an older environment to express

An environment the setup script made before January 2027 is a standard one,
where a first visit to a sleeping app takes about half a minute. The **Switch to
Azure Express** workflow changes it in place, for CodeLens and FluxDB together
and at the same price:

1. Let both projects deploy their current `master`. Older versions kept their
   data on an Azure Files share, which express cannot mount; the deploy copies
   the last snapshot to Blob Storage by itself.
2. Open **Actions → Switch to Azure Express → Run workflow** and leave the choice
   as it is. It takes an hour or two, nearly all of it waiting for Azure, and
   both sites are offline for 15 to 60 minutes of that.

It first asks Azure whether the environment can move. Then it rehearses: a
throwaway express environment runs copies of both apps, with demo data and
made-up secrets, and the run's page shows how long a first visit to each takes.
A student subscription can have only one environment in each region, so the
copies run in Canada Central, or in France Central or Norway East if Azure
refuses them there.

That environment is made a standard one and express again, which is the change
itself, to see that the copies keep their web addresses. If anything goes wrong,
the workflow stops there and nothing has happened to the real one.

After the switch itself, both apps have to answer at the web addresses they had
before. If one does not, or the switch fails, it is undone. Running the workflow
again picks up one that was interrupted. At the end both apps are left to fall
asleep, and the run's page shows how long a first visit takes now. A computer that
opened a site in the hour before may need that long to find it again, because DNS
answers are kept for an hour.

A student subscription may also be limited to one standard environment in all
regions together, and the real one is it. The copies' environment can then only
be archived and restored as express, which is the second half of the change, and
the switch goes ahead if they kept their web addresses. To look at that first,
pick **yes, but stop if only part of it can be tried**.

The web addresses should stay the same. Microsoft's FAQ
[said in May 2026](https://github.com/MicrosoftDocs/azure-docs/blob/373057730e921709db1c345d74af429035f9f87a/articles/container-apps/express-faq.yml#L157-L173)
that archiving and restoring an environment keeps its domain and changes its IP
addresses, and that asking for express does both steps by itself. The
[present one](https://learn.microsoft.com/en-us/azure/container-apps/express-faq#migration)
is shorter: it describes the two steps, and promises unchanged addresses only for
the migrations Microsoft starts. That is why the workflow tries it on copies and
checks the real addresses afterwards.

To go back to a standard environment, in Cloud Shell:

```bash
az containerapp env update -n cae-portfolio -g rg-portfolio --environment-mode workloadprofiles
```

## Keeping an eye on the credit

- Remaining credit: <https://www.microsoftazuresponsorships.com/Balance>, or the
  **Education** page in the portal.
- Spend by resource: **Cost Management → Cost analysis**, scoped to
  `rg-portfolio`.
- The budget created by the setup script emails you at 50% and 100% of $8 a
  month, and when the forecast passes $8. Twelve months of $8 is the whole
  credit; normal use is far below it.
- To stop CodeLens completely: `az containerapp delete -n codelens -g rg-portfolio`.
  The snapshots stay in Blob Storage, and the next deploy restores them.
- To remove everything for both projects: `az group delete -n rg-portfolio`.

## Troubleshooting

**`RequestDisallowedByPolicy` … "A tag named … is required".** A policy in your
organization wants tags the script didn't set or different values. Set the
values with `TAG_OWNER`, `TAG_COST_CENTER` or `TAG_IAC_MANAGED`, add missing tags
with `EXTRA_TAGS='Name=value'`, and re-run.

**`ExpressEnvironmentResourceNotSupported` ('Storage' resources are not supported
on express environments).** A version from before January 2027, which mounts a
file share, is being deployed to an express environment. Deploy the current
`master`, or run the latest setup script.

**The environment fails in one region with an Azure-side error** (for example
"There is not enough space on the disk"). The script removes the half-created
environment and tries the next allowed region on its own; re-running is safe.

**`RequestDisallowedByAzure` during setup.** Azure for Students only allows a
few regions. The script reads the allowed list and tries them in order; if it
still fails, find the list under **Policy → Assignments → Allowed resource
deployment regions** and run `LOCATION=<region> bash CodeLens/deploy/azure/setup.sh`.

**`AADSTS700213` / "No matching federated identity record" at Azure login.**
The identity only trusts workflows running on `master` of this repository. Run
the workflow from `master`, or re-run the setup script if the repository was
renamed.

**"The image is private".** See step 4.

**The app never becomes healthy.** Look at the logs (step 5). A configuration
error from `scripts/check-config.mjs` names the variable to fix. `az containerapp
revision list -n codelens -g rg-portfolio -o table` shows whether the newest
revision started.

**Data went back in time.** A snapshot is taken every minute while something
changes and on every graceful stop, so only a crash can lose writes, and at
most the last minute of them. During a deploy, writes that reach the old
version in its final seconds can also be lost.
