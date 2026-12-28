# Turn on HTTPS

One free certificate from AWS Certificate Manager covers `app.cloudcarts.shop` on all three clouds.
It is valid for 198 days.

## Steps

1. Niraj, once: create the certificate and save it in the git-ignored folder `certs`.

   ```powershell
   .\scripts\cert-export.ps1
   ```

2. Give `certs\tls.crt` and `certs\tls.key` to the owners of the Azure and Google clusters **in private**.
   The key is a secret. Never put it on GitHub or in a group chat.

3. In each running cluster, after its start script has finished:

   ```powershell
   .\scripts\tls-install.ps1 -Context cloudcart-aws
   ```

   For the other clouds use `cloudcart-azure` or `cloudcart-gcp`.

4. Open `https://app.cloudcarts.shop`. The browser must show no warning.

## Good to know

- Run step 3 again after every start script. A start script installs the chart with HTTPS off.
- Turn it on in the standbys too. Otherwise HTTPS stops working when customers move to a standby.
- HTTP stays open and does not redirect. The Route 53 health checks use HTTP, and they count a redirect
  as healthy, so a redirect could hide a broken cloud.
- AWS renews the certificate, but not the copies in the clusters. After a renewal, repeat steps 1 to 3.
- Do not delete the `_...app.cloudcarts.shop` record in Route 53. AWS needs it for the renewal.
