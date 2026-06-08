# AKS + Application Gateway + Azure Front Door

This repo provisions a simple end-to-end path for serving an AKS workload through Azure Application Gateway and Azure Front Door Premium.

The design uses Application Gateway as the region-level ingress tier in front of the AKS service, so Azure Front Door can terminate at a regional gateway while the downstream path into the cluster stays on private IP space.

The deployed request path is:

`Client -> Azure Front Door Premium -> Private Link -> Application Gateway -> AKS internal LoadBalancer service -> demoapp pods`

The main deployment script is [setup.ps1](setup.ps1). It creates:

- An AKS cluster on Azure CNI in an existing VNet layout
- A `demoapp` deployment with two replicas
- A private AKS `LoadBalancer` service on `10.40.2.10`
- An Application Gateway `Standard_v2` instance with public and private frontend IPs
- An Azure Front Door Premium profile and endpoint
- A private Azure Front Door origin connection to Application Gateway

## Repo Contents

- [setup.ps1](setup.ps1): deploys the full environment.
- [k8s/deployment.yaml](k8s/deployment.yaml): deploys the sample app (`mcr.microsoft.com/azuredocs/aks-helloworld:v1`).
- [k8s/service.yaml](k8s/service.yaml): creates the private AKS internal load balancer service for `demoapp`.
- [test-curl.ps1](test-curl.ps1): resolves the Azure Front Door default hostname, prints it, and runs a verbose public `curl.exe` request against the Front Door endpoint.
- [show-targets.ps1](show-targets.ps1): prints the live addresses and names used by the deployment, including the Front Door FQDN, origin IP, connectivity type, Application Gateway IPs, backend pool target IPs, and the AKS `demoapp` service IP.

## Prerequisites

- PowerShell on Windows
- Azure CLI logged into the target subscription
- `kubectl`
- Permission to create AKS, networking, Application Gateway, and Front Door resources

## Deploy

Run the deployment with a short global suffix used to derive the Azure Front Door endpoint name:

```powershell
.\setup.ps1 -globalSuffix "a1b2" -location "centralus"
```

Important implementation details in this repo:

- The Azure Front Door endpoint name is derived as `afdaksagafd<globalSuffix>`.
- The AKS service is intentionally private and pinned to `10.40.2.10` by annotation.
- The Application Gateway listener is moved to the private frontend before Azure Front Door is connected.
- The script explicitly starts Application Gateway and waits for `operationalState == 'Running'`.

## How the Private Connectivity Works

The private part of the design is the Azure Front Door to origin connection, not the client to Front Door connection.

Microsoft documents that Azure Front Door Premium can use Private Link to connect to supported origins, including Application Gateway and internal load balancers used by services such as AKS. When Private Link is enabled for an origin, Azure Front Door creates a managed private endpoint request that must be approved before traffic can flow privately. After approval, traffic from Front Door to the origin stays on the Microsoft backbone instead of requiring the origin to be publicly reachable.

In this repo, the origin is Application Gateway. Application Gateway Private Link is enabled on a frontend IP configuration, and Azure Front Door is configured to use that private origin path. The [show-targets.ps1](show-targets.ps1) helper reports this as:

```text
AFD to AGW connectivity: Private Link
```

On the backend side, Application Gateway forwards to the AKS service IP exposed by an internal Azure Load Balancer. Microsoft documents that an AKS service annotated with `service.beta.kubernetes.io/azure-load-balancer-internal: "true"` is created as an internal load balancer with a private IP in the cluster VNet. This repo also specifies:

- `service.beta.kubernetes.io/azure-load-balancer-internal-subnet: "aksapps"`
- `service.beta.kubernetes.io/azure-load-balancer-ipv4: "10.40.2.10"`

That means the `demoapp` service is reachable privately inside the VNet, while external client traffic enters through Azure Front Door.

Taken together, this means the traffic path from Azure Front Door to Application Gateway and from Application Gateway to the AKS service remains private end to end. In this repo, Application Gateway is the regional control point for ingress into the cluster, which makes the pattern suitable for regional-level management of cluster traffic behind a single gateway tier.

## Notes on Private Link Service and Origins

For Azure Front Door private origins, Microsoft Learn describes the connection as Private Link from Front Door to the origin, with an approval flow on the origin side. For Application Gateway specifically, Microsoft documents that you first configure Application Gateway Private Link on the gateway, then configure the Azure Front Door origin to use that private connectivity and approve the resulting private endpoint connection.

For AKS, Microsoft also documents a separate pattern where an internal load balancer service can expose an Azure Private Link Service by using annotations such as `service.beta.kubernetes.io/azure-pls-create: "true"`. This repo does not use that AKS PLS pattern. Instead, it uses:

- AKS internal load balancer for the Kubernetes service
- Application Gateway as the Azure Front Door origin
- Private Link between Azure Front Door and Application Gateway

That distinction matters: the AKS service remains private behind Application Gateway, while Azure Front Door privately reaches Application Gateway rather than reaching AKS directly.

## Verify the Deployment

### Show the live targets

```powershell
.\show-targets.ps1 -globalSuffix "a1b2"
```

Example output:

```text
AFD FQDN: afdaksagafda1b2-gebhhecucaatccan.b02.azurefd.net
AFD origin IP: 10.40.0.10
AFD to AGW connectivity: Private Link
App Gateway public IP: 20.80.111.110
App Gateway private IP: 10.40.0.10
AGW backend pool target IPs:
- 10.40.2.10
AKS demoapp service IP: 10.40.2.10
```

### Test the public Azure Front Door endpoint

```powershell
.\test-curl.ps1 -globalSuffix "a1b2"
```

The script:

- Resolves the Azure Front Door default hostname
- Prints the FQDN in use
- Runs `curl.exe -v` against `https://<afd-fqdn>/`

This validates the public client entry point. It does not directly probe the private Application Gateway IP.

## Key Azure Resources Created

- Resource group: `rg-aks-ag-afd`
- AKS cluster: `aksagafd`
- Application Gateway: `agwAksAgAfd`
- Azure Front Door profile: `afdAksAgAfd`
- Azure Front Door endpoint: `afdaksagafd<globalSuffix>`
- Origin group: `ogAksAgAfd`
- Origin: `originAksAgAfd`
- Route: `routeAksAgAfd`

## Microsoft Learn References

- [Azure Front Door Private Link overview](https://learn.microsoft.com/en-us/azure/frontdoor/private-link)
- [Azure Front Door Premium to Application Gateway with Private Link](https://learn.microsoft.com/en-us/azure/frontdoor/how-to-enable-private-link-application-gateway)
- [Application Gateway Private Link overview](https://learn.microsoft.com/en-us/azure/application-gateway/private-link)
- [AKS internal load balancer services](https://learn.microsoft.com/en-us/azure/aks/internal-lb)