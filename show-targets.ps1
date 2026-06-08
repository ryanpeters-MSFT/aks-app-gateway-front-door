param(
	[string]$globalSuffix = "a1b2",
	[string]$group = "rg-aks-ag-afd",
	[string]$afdProfile = "afdAksAgAfd",
	[string]$appGw = "agwAksAgAfd",
	[string]$cluster = "aksagafd",
	[string]$originGroup = "ogAksAgAfd",
	[string]$origin = "originAksAgAfd",
	[string]$appName = "demoapp",
	[string]$namespace = "default"
)

$afdEndpoint = "afdaksagafd$globalSuffix"

# resolve front door values
$afdHost = az afd endpoint show -g $group --profile-name $afdProfile -n $afdEndpoint --query hostName -o tsv
$originJson = az afd origin show -g $group --profile-name $afdProfile --origin-group-name $originGroup -n $origin -o json | ConvertFrom-Json
$originIp = $originJson.hostName
$originConnectivity = if ($originJson.sharedPrivateLinkResource -and $originJson.sharedPrivateLinkResource.privateLink -and $originJson.sharedPrivateLinkResource.privateLink.id) {
	"Private Link"
}
else {
	"Direct"
}

# resolve application gateway values
$appGwJson = az network application-gateway show -g $group -n $appGw -o json | ConvertFrom-Json
$appGwPublicIpId = $appGwJson.frontendIPConfigurations |
	Where-Object { $_.publicIPAddress -and $_.publicIPAddress.id } |
	Select-Object -ExpandProperty publicIPAddress |
	Select-Object -ExpandProperty id -First 1
$appGwPublicIp = if ($appGwPublicIpId) {
	az network public-ip show --ids $appGwPublicIpId --query ipAddress -o tsv
}

$appGwPrivateIp = $appGwJson.frontendIPConfigurations |
	Where-Object { $_.privateIPAddress } |
	Select-Object -ExpandProperty privateIPAddress -First 1

$backendPoolIps = @(
	$appGwJson.backendAddressPools |
	ForEach-Object { $_.backendAddresses } |
	Where-Object { $_ } |
	ForEach-Object { $_ } |
	Where-Object { $_.ipAddress } |
	Select-Object -ExpandProperty ipAddress
)

# resolve aks service ip
$serviceIp = az aks command invoke -g $group -n $cluster -c "kubectl get service $appName -n $namespace -o jsonpath='{.status.loadBalancer.ingress[0].ip}'" --query logs -o tsv
if (-not $serviceIp) {
	$serviceIp = az aks command invoke -g $group -n $cluster -c "kubectl get service $appName -n $namespace -o jsonpath='{.spec.loadBalancerIP}'" --query logs -o tsv
}
$serviceIp = $serviceIp.Trim()

"AFD FQDN: $afdHost"
"AFD origin IP: $originIp"
"AFD to AGW connectivity: $originConnectivity"
"App Gateway public IP: $appGwPublicIp"
"App Gateway private IP: $appGwPrivateIp"
"AGW backend pool target IPs:"
if ($backendPoolIps.Count -gt 0) {
	$backendPoolIps | ForEach-Object { "- $_" }
}
else {
	"- none found"
}
"AKS demoapp service IP: $serviceIp"