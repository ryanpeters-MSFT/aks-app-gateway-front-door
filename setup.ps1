param(
		[string]$globalSuffix = "a1b2",
		[string]$location = "centralus"
)

# names
$group = "rg-aks-ag-afd"
$vnet = "vnetAksAgAfd"
$appGwSubnet = "appgw"
$aksSubnet = "aksnodes"
$aksAppSubnet = "aksapps"
$appGwPlSubnet = "appgwpl"
$cluster = "aksagafd"
$appGw = "agwAksAgAfd"
$appGwPip = "pipAgwAksAgAfd"
$appGwPrivateLink = "afdpl"
$afdProfile = "afdAksAgAfd"
$afdEndpoint = "afdaksagafd$globalSuffix"
$originGroup = "ogAksAgAfd"
$origin = "originAksAgAfd"
$route = "routeAksAgAfd"
$appName = "demoapp"

# addresses
$vnetCidr = "10.40.0.0/16"
$appGwSubnetCidr = "10.40.0.0/24"
$aksSubnetCidr = "10.40.1.0/24"
$aksAppSubnetCidr = "10.40.2.0/24"
$appGwPlSubnetCidr = "10.40.3.0/24"
$appGwPrivateIp = "10.40.0.10"
$serviceIp = "10.40.2.10"
$serviceCidr = "10.41.0.0/16"
$dnsServiceIp = "10.41.0.10"

# deploy shared network
az group create -n $group -l $location
az network vnet create -g $group -n $vnet -l $location --address-prefixes $vnetCidr --subnet-name $appGwSubnet --subnet-prefixes $appGwSubnetCidr
az network vnet subnet create -g $group --vnet-name $vnet -n $aksSubnet --address-prefixes $aksSubnetCidr
az network vnet subnet create -g $group --vnet-name $vnet -n $aksAppSubnet --address-prefixes $aksAppSubnetCidr
az network vnet subnet create -g $group --vnet-name $vnet -n $appGwPlSubnet --address-prefixes $appGwPlSubnetCidr --private-link-service-network-policies Disabled
$aksSubnetId = az network vnet subnet show -g $group --vnet-name $vnet -n $aksSubnet --query id -o tsv
$vnetId = az network vnet show -g $group -n $vnet --query id -o tsv

# deploy aks and the private load balancer service
az aks create -g $group -n $cluster -l $location -c 1 --generate-ssh-keys --network-plugin azure --vnet-subnet-id $aksSubnetId --service-cidr $serviceCidr --dns-service-ip $dnsServiceIp --load-balancer-sku standard
$principalId = az aks show -g $group -n $cluster --query identity.principalId -o tsv
az role assignment create --assignee-object-id $principalId --assignee-principal-type ServicePrincipal --role "Network Contributor" --scope $vnetId
az aks get-credentials -g $group -n $cluster --overwrite-existing
kubectl apply -f "$PSScriptRoot\k8s\deployment.yaml"
kubectl apply -f "$PSScriptRoot\k8s\service.yaml"
kubectl rollout status deployment/$appName --timeout=10m

# deploy application gateway with a private frontend and private link
az network public-ip create -g $group -n $appGwPip --sku Standard --allocation-method Static
az network application-gateway create `
	-g $group `
	-n $appGw `
	-l $location `
	--sku Standard_v2 `
	--capacity 1 `
	--priority 100 `
	--public-ip-address $appGwPip `
	--vnet-name $vnet `
	--subnet $appGwSubnet `
	--private-ip-address $appGwPrivateIp `
	--frontend-port 80 `
	--http-settings-port 80 `
	--http-settings-protocol Http `
	--routing-rule-type Basic `
	--servers $serviceIp
$listener = az network application-gateway http-listener list -g $group --gateway-name $appGw --query "[0].name" -o tsv
az network application-gateway http-listener update -g $group --gateway-name $appGw -n $listener --frontend-ip appGatewayPrivateFrontendIP
az network application-gateway private-link add -g $group --gateway-name $appGw -n $appGwPrivateLink --frontend-ip appGatewayPrivateFrontendIP --subnet $appGwPlSubnet --primary true
az network application-gateway start -g $group -n $appGw --no-wait
az network application-gateway wait -g $group -n $appGw --custom "operationalState=='Running'" --interval 30 --timeout 1800
$appGwId = az network application-gateway show -g $group -n $appGw --query id -o tsv
$privateLinkGroupId = az network private-link-resource list --id $appGwId --query "[0].properties.groupId" -o tsv

# deploy front door and connect privately to application gateway
az afd profile create -g $group -n $afdProfile --sku Premium_AzureFrontDoor
az afd endpoint create -g $group --profile-name $afdProfile -n $afdEndpoint --enabled-state Enabled
$afdHost = az afd endpoint show -g $group --profile-name $afdProfile -n $afdEndpoint --query hostName -o tsv
az afd origin-group create -g $group --profile-name $afdProfile -n $originGroup --enable-health-probe true --probe-request-type GET --probe-protocol Http --probe-path / --probe-interval-in-seconds 30 --sample-size 4 --successful-samples-required 3 --additional-latency-in-milliseconds 50
az afd origin create `
	-g $group `
	--profile-name $afdProfile `
	--origin-group-name $originGroup `
	-n $origin `
	--host-name $appGwPrivateIp `
	--origin-host-header $afdHost `
	--priority 1 `
	--weight 1000 `
	--enabled-state Enabled `
	--http-port 80 `
	--enable-private-link true `
	--private-link-resource $appGwId `
	--private-link-sub-resource-type $privateLinkGroupId `
	--private-link-location $location `
	--private-link-request-message "approve front door to application gateway"
$privateEndpointConnectionId = az network private-endpoint-connection list -g $group -n $appGw --type Microsoft.Network/applicationGateways --query "[0].id" -o tsv
az network private-endpoint-connection approve --id $privateEndpointConnectionId -d "approved for front door"
az afd route create -g $group --profile-name $afdProfile --endpoint-name $afdEndpoint -n $route --origin-group $originGroup --supported-protocols Http Https --patterns-to-match "/*" --forwarding-protocol HttpOnly --https-redirect Enabled --link-to-default-domain Enabled

# print test targets
"curl -i https://$afdHost/"
"curl -i http://$appGwPrivateIp/ -H 'Host: $afdHost'"
