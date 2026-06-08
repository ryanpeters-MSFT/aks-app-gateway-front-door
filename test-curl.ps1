param(
	[string]$group = "rg-aks-ag-afd",
	[string]$afdProfile = "afdAksAgAfd",
	[string]$globalSuffix = "a1b2"
)

$afdEndpoint = "afdaksagafd$globalSuffix"

# resolve the default front door hostname
$afdHost = az afd endpoint show -g $group --profile-name $afdProfile -n $afdEndpoint --query hostName -o tsv

# output the fqdn being tested
Write-Host "AFD FQDN: $afdHost"

# test front door with verbose output
curl.exe -v "https://$afdHost/"
