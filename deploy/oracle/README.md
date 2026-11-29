# Running the SwiftRide API on Oracle Cloud (free)

**Why:** the captain face check needs about 610 MB of memory. Render's free and Starter plans have 512 MB, so every face check crashed the server. Oracle's Always Free Arm server has room for it and never sleeps.

## 1. Create the server (you, about 20 minutes)

1. **Sign up** at <https://www.oracle.com/cloud/free/>. Oracle needs a debit or credit card to check your identity; Always Free resources aren't charged.
   - Choose **India South (Hyderabad)** or **India West (Mumbai)** as the home region. You can't change it later.
2. **Create the server:** menu → Compute → Instances → **Create instance**.
   - Name: `swiftride-api`
   - Image: **Canonical Ubuntu 24.04**
   - Shape: Ampere → **VM.Standard.A1.Flex**, **1 OCPU, 2 GB memory** (marked "Always Free-eligible").
   - Networking: keep "Create new virtual cloud network" and **Assign a public IPv4 address**.
   - SSH keys: **Paste public keys**, then paste the key from `~/.ssh/swiftride_oracle.pub` on the computer that runs the setup.
   - If Oracle says "Out of capacity", pick another availability domain or try again later.
3. **Open the web ports:** on the instance page → Primary VNIC → Subnet → Security → Default security list → **Add ingress rules**:
   - Source CIDR `0.0.0.0/0`, IP protocol TCP, destination port `80`
   - the same again for port `443`
4. Copy the instance's **Public IP address**.

**Why 2 GB:**
- The API uses about 1 GB with the face models loaded.
- Oracle may take back free servers it sees as idle for 7 days: processor, network and memory all under 20%. Keeping memory use above 20% keeps this one from looking idle.

## 2. Set up the server

From the computer with the SSH key (replace `IP`):

```bash
scp -i ~/.ssh/swiftride_oracle -r deploy/oracle ubuntu@IP:/tmp/swiftride-setup
ssh -i ~/.ssh/swiftride_oracle ubuntu@IP 'sudo bash /tmp/swiftride-setup/setup.sh IP-WITH-DASHES.sslip.io'
```

- `IP-WITH-DASHES.sslip.io` (for example `140-238-1-2.sslip.io`) is a free web address that points at your server, with no sign-up.
- Use your own domain later (see below).

## 3. Settings

- The secrets go in `/etc/swiftride/api.env` on the server, which only root can read.
- Use the same values as on Render: `DB_CONNECT`, `JWT_SECRET`, `ADMIN_KEY`, `CORS_ORIGINS`. Then existing logins and the admin key keep working.
- To edit the file, log in to the server and run:

  ```bash
  sudo nano /etc/swiftride/api.env
  sudo systemctl restart swiftride-api
  ```

## 4. Switch over

1. **MongoDB Atlas** → Network Access: add the server's IP.
2. **Vercel** → Environment Variables: set `VITE_BASE_URL` to `https://IP-WITH-DASHES.sslip.io`, then **Redeploy**.
3. **Test:** a rider sign-up, a captain verification with the face check, and a ride.
4. **Render:** suspend the old service. Then remove `0.0.0.0/0` from Atlas, so only this server can reach the database.

Don't leave both servers running: each one only sends ride offers to the phones connected to it.

## Day to day

| Task | Command (on the server) |
|---|---|
| Update to the latest `main` | `sudo bash /opt/swiftride/deploy/oracle/deploy.sh` |
| Live logs | `journalctl -u swiftride-api -f` |
| Restart | `sudo systemctl restart swiftride-api` |
| Health | `curl https://YOUR-ADDRESS/health` |

**Your own domain later:**
1. Add an `A` record for `api.yourdomain` pointing at the server's IP.
2. Run `sudo bash /opt/swiftride/deploy/oracle/setup.sh api.yourdomain`.
3. Update `VITE_BASE_URL` on Vercel.
