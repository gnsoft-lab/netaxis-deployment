# NetAxis OpenWrt Device Activation & Onboarding

This guide explains how to connect an installed NetAxis OpenWrt Agent to a NetAxis Cloud Manager instance.

Installing the agent does **not** by itself register the device with the cloud. After installation, an administrator must prepare the device in the NetAxis portal, generate a device-specific one-time activation code, and run the activation utility on the OpenWrt device. The activation utility saves the enrollment credential securely and starts the agent. The agent then completes device claiming and establishes authenticated communication with the configured NetAxis cloud.

## 1. Before you begin

Confirm that:

- The NetAxis OpenWrt Agent is installed and its service is available.
- The OpenWrt device has working network connectivity and DNS.
- The device can reach the selected NetAxis Cloud URL over HTTPS.
- You can sign in to the target NetAxis Cloud Manager portal and manage device provisioning.
- You have root access and an interactive SSH or local terminal on the OpenWrt device.

Use the device's wired/LAN connection where possible. Applying cloud configuration later may reload network services and interrupt a management connection.

## 2. Prepare the device in the NetAxis portal

1. Sign in to the NetAxis Cloud Manager instance that will manage this OpenWrt device.
2. Open the device provisioning workflow and create or select the pending provisioning record for the device.
3. Make sure the provisioning record is associated with the correct device MAC address.
4. Generate an activation code for that device using the portal.
5. Keep the activation code available for the next step. It is a one-time credential: do not put it in shell history, logs, source control, or a support message.

The activation code must belong to the device being activated. On the router, `agent-activate` prints the MAC address it detected; compare that address with the device record in the portal before entering the code.

## 3. Configure the NetAxis Cloud URL and activate the device

On the OpenWrt device, run the activation utility as root:

```sh
agent-activate
```

The utility identifies the device MAC and prompts for two inputs.

### Input 1 — NetAxis Cloud URL

The utility displays the currently configured cloud URL as the default. Enter the HTTPS URL for the NetAxis Cloud Manager instance where this device will be managed.

For example, a customer using a self-hosted instance might enter:

```text
https://cloud.example.com
```

For the standard NetAxis cloud, the default is:

```text
https://cloud.netaxis.tech
```

Press **Enter** to accept the displayed default, or enter the customer's cloud URL to use a different instance.

Enter only the HTTPS origin (scheme and hostname, with an optional port). Do **not** append a path such as `/api` or `/api/onboarding/activate`, and do not include a query string or fragment. The activation utility constructs the onboarding endpoint itself.

### Input 2 — One-time activation code

At the next prompt, paste or type the one-time activation code generated for this device in the NetAxis portal. The input is hidden while typing; the code will not be echoed to the terminal.

The utility sends the device MAC address and activation code to the selected cloud instance over HTTPS. It validates the response and, on success, securely stores the server URL and enrollment credential in the agent configuration. It removes any previous persisted Device JWT only after the new enrollment credential has been saved, then starts the agent.

A successful activation displays messages similar to:

```text
NetAxis activation for MAC aa:bb:cc:dd:ee:ff
Enter NetAxis Cloud URL [https://cloud.netaxis.tech]:
Enter the one-time activation code (input hidden):
Activation code redeemed for aa:bb:cc:dd:ee:ff; enrollment key stored securely and agent started.
Verify that provisioning reaches claimed state in NetAxis before treating activation as complete.
```

The MAC shown above is an example only. Confirm that the actual MAC printed by your device matches the provisioning record in the portal.

## 4. Verify that onboarding and communication are established

Activation-code redemption is the start of onboarding, not the final success condition. After the utility starts the agent, the agent uses the saved enrollment credential to complete its bootstrap and claim flow and establish device authentication with the selected cloud instance.

### Check the agent service

On the OpenWrt device, run:

```sh
/etc/init.d/agent-openwrt status
```

The expected service status is:

```text
running
```

### Check the agent authentication log

Run:

```sh
logread | grep -E 'agent-openwrt|AUTH|SYSTEM' | tail -n 40
```

Look for successful authentication messages. For example:

```text
[agent][INFO][AUTH] Device JWT saved successfully
[agent][INFO][AUTH] Device authentication established
```

After a subsequent restart, the agent should load its persisted Device JWT. Do not print or share the contents of `/etc/agent/env` or `/etc/agent/token`; they contain credentials.

### Confirm the device state in the portal

Return to the same NetAxis Cloud Manager instance used in Step 3 and locate the device by MAC address.

Do not consider activation complete until the provisioning state reaches **Claimed**. Confirm that the device also becomes **Online** or otherwise shows current connectivity in the portal.

Once the device is claimed and online, make a small, safe configuration change from the portal and verify that the agent receives, applies, and reports the result. Avoid changing Wi-Fi or network settings for the first synchronization test unless you have alternate access to the router.

## 5. Security notes

- Activation codes are one-time credentials. Keep them private and use the code generated for the matching device.
- The activation code is entered without terminal echo and is not written to the agent environment file.
- The enrollment credential and Device JWT are sensitive. Never copy their values into logs, tickets, screenshots, or documentation.
- The activation utility stores the agent environment file with root-only permissions.
- Use an HTTPS cloud URL with a valid certificate. Do not disable TLS certificate verification.
- Do not share the contents of `/etc/agent/env`, `/etc/agent/token`, or any `.activation-response.*` file.

## 6. Troubleshooting

### The utility rejects the cloud URL

Enter an HTTPS origin only, for example `https://cloud.example.com`. Remove any path such as `/api`, any trailing endpoint path, query string, or fragment. The utility appends `/api/onboarding/activate` itself.

### The activation code is invalid or expired

Check that the code was generated for the MAC address printed by `agent-activate` and belongs to a pending provisioning record in the selected cloud instance. Generate a fresh code in the portal when required. Do not assume a previously redeemed code can be reused.

### Activation request fails

Check DNS, network reachability, the cloud URL, HTTPS certificate validity, and the portal's provisioning status. If the request may have reached the server, check the provisioning record before generating another code.

When the activation request fails, the utility leaves the agent stopped and does not change the local credentials. After correcting the cause and confirming the provisioning state, use a fresh valid code if necessary and run `agent-activate` again.

### Activation succeeds but the device does not reach Claimed

Check the agent service and authentication log:

```sh
/etc/init.d/agent-openwrt status
logread | grep -E 'agent-openwrt|AUTH|SYSTEM' | tail -n 40
```

Confirm that the configured cloud URL is the intended instance and that the device's provisioning record is eligible for claiming. Do not share credential files or raw activation responses when requesting support.

If the utility reports that an activation response was retained for local recovery, keep that file private and root-only. Do not delete it or share it; contact the NetAxis administrator or support team for recovery guidance.

### The device is Claimed but not Online

Check that the router still has a default route, working DNS, and HTTPS connectivity to the configured cloud URL. Check the agent service and recent logs for runtime-reporting or TLS errors.

## 7. Completion checklist

Device activation and onboarding are complete when all of the following are true:

- [ ] The correct NetAxis Cloud URL was entered or accepted.
- [ ] The activation code generated in the portal for this device was redeemed successfully.
- [ ] The `agent-openwrt` service is running.
- [ ] The agent has established device authentication.
- [ ] The portal shows the device provisioning state as **Claimed**.
- [ ] The portal shows the device as **Online** or confirms current connectivity.
- [ ] A test configuration change was received, applied, and reported successfully.
