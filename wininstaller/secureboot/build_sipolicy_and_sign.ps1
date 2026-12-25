param(
    [Parameter(Mandatory=$true)][string]$CertsDir,
    [Parameter(Mandatory=$true)][string]$DriversDir,
    [Parameter(Mandatory=$true)][string]$PfxPass,
    [Parameter(Mandatory=$true)][string]$OutDir
)

$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$PublicDir  = Join-Path $CertsDir "public"
$PrivateDir = Join-Path $CertsDir "private"

# Locate Windows SDK signtool.exe
$SignTool = Get-ChildItem -Path "${env:ProgramFiles(x86)}\Windows Kits\10\bin" -Filter "signtool.exe" -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -match '\\x64\\signtool\.exe$' } |
    Sort-Object FullName -Descending |
    Select-Object -First 1 -ExpandProperty FullName
if (-not $SignTool) {
    throw "signtool.exe (x64) not found under Windows Kits\10\bin"
}
Write-Host "Using signtool: $SignTool"

# Import PipaSB Root / Intermediate / PCA / RootPK certs non-interactively into LocalMachine\Root & CA
# (Import-Certificate into CurrentUser\Root triggers a blocking Windows modal dialog on CI runners!)
foreach ($cerName in @("PipaSB-Root.cer", "PipaSB-RootPK.cer")) {
    & certutil.exe -addstore -f Root (Join-Path $PublicDir $cerName) | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "certutil failed adding $cerName to Root" }
}
foreach ($cerName in @("PipaSB-CA.cer", "PipaSB-PCA.cer")) {
    & certutil.exe -addstore -f CA (Join-Path $PublicDir $cerName) | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "certutil failed adding $cerName to CA" }
}
Write-Host "Imported PipaSB Root/PK/CA/PCA certs into LocalMachine stores."

# 1. Create base SiPolicy.xml with Microsoft default signers + custom PipaSB signers (via ConfigCI Add-SignerRule)
$BaseXml = Join-Path $OutDir "SiPolicy.xml"
@"
<?xml version="1.0" encoding="utf-8"?>
<SiPolicy xmlns="urn:schemas-microsoft-com:sipolicy" PolicyType="Base Policy">
  <VersionEx>10.0.3.0</VersionEx>
  <PolicyTypeID>{A244370E-44C9-4C06-B551-F6016E563076}</PolicyTypeID>
  <PlatformID>{2E07F7E4-194C-4D20-B7C9-6F44A6C5A234}</PlatformID>
  <Rules>
    <Rule><Option>Enabled:Advanced Boot Options Menu</Option></Rule>
    <Rule><Option>Disabled:Script Enforcement</Option></Rule>
    <Rule><Option>Enabled:Inherit Default Policy</Option></Rule>
    <Rule><Option>Enabled:Update Policy No Reboot</Option></Rule>
    <Rule><Option>Enabled:Allow Supplemental Policies</Option></Rule>
  </Rules>
  <EKUs>
    <EKU ID="ID_EKU_WINDOWS" Value="010A2B0601040182370A0306" />
    <EKU ID="ID_EKU_WHQL" Value="010A2B0601040182370A0305" />
    <EKU ID="ID_EKU_ELAM" Value="010A2B0601040182373D0401" />
    <EKU ID="ID_EKU_HAL_EXT" Value="010a2b0601040182373d0501" />
    <EKU ID="ID_EKU_RT_EXT" Value="010a2b0601040182370a0315" />
    <EKU ID="ID_EKU_STORE" FriendlyName="Windows Store EKU" Value="010a2b0601040182374c0301" />
    <EKU ID="ID_EKU_DCODEGEN" FriendlyName="Dynamic Code Generation EKU" Value="010A2B0601040182374C0501" />
    <EKU ID="ID_EKU_AM" FriendlyName="AntiMalware EKU" Value="010a2b0601040182374c0b01" />
  </EKUs>
  <FileRules>
    <FileAttrib ID="ID_FILEATTRIB_REFRESH_POLICY" FriendlyName="RefreshPolicy.exe FileAttribute" FileName="RefreshPolicy.exe" MinimumFileVersion="10.0.19042.0" />
  </FileRules>
  <Signers>
    <Signer ID="ID_SIGNER_WINDOWS_PRODUCTION" Name="Microsoft Product Root 2010 Windows EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_WINDOWS" /></Signer>
    <Signer ID="ID_SIGNER_ELAM_PRODUCTION" Name="Microsoft Product Root 2010 ELAM EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_ELAM" /></Signer>
    <Signer ID="ID_SIGNER_HAL_PRODUCTION" Name="Microsoft Product Root 2010 HAL EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_HAL_EXT" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_SHA2" Name="Microsoft Product Root 2010 WHQL EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_SHA1" Name="Microsoft Product Root WHQL EKU SHA1"><CertRoot Type="Wellknown" Value="05" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_MD5" Name="Microsoft Product Root WHQL EKU MD5"><CertRoot Type="Wellknown" Value="04" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_WINDOWS_PRODUCTION_USER" Name="Microsoft Product Root 2010 Windows EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_WINDOWS" /></Signer>
    <Signer ID="ID_SIGNER_ELAM_PRODUCTION_USER" Name="Microsoft Product Root 2010 ELAM EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_ELAM" /></Signer>
    <Signer ID="ID_SIGNER_HAL_PRODUCTION_USER" Name="Microsoft Product Root 2010 HAL EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_HAL_EXT" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_SHA2_USER" Name="Microsoft Product Root 2010 WHQL EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_SHA1_USER" Name="Microsoft Product Root WHQL EKU SHA1"><CertRoot Type="Wellknown" Value="05" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_MD5_USER" Name="Microsoft Product Root WHQL EKU MD5"><CertRoot Type="Wellknown" Value="04" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_WINDOWS_FLIGHT_ROOT" Name="Microsoft Flighting Root 2014 Windows EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_WINDOWS" /></Signer>
    <Signer ID="ID_SIGNER_ELAM_FLIGHT" Name="Microsoft Flighting Root 2014 ELAM EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_ELAM" /></Signer>
    <Signer ID="ID_SIGNER_HAL_FLIGHT" Name="Microsoft Flighting Root 2014 HAL EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_HAL_EXT" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_FLIGHT_SHA2" Name="Microsoft Flighting Root 2014 WHQL EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_WINDOWS_FLIGHT_ROOT_USER" Name="Microsoft Flighting Root 2014 Windows EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_WINDOWS" /></Signer>
    <Signer ID="ID_SIGNER_ELAM_FLIGHT_USER" Name="Microsoft Flighting Root 2014 ELAM EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_ELAM" /></Signer>
    <Signer ID="ID_SIGNER_HAL_FLIGHT_USER" Name="Microsoft Flighting Root 2014 HAL EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_HAL_EXT" /></Signer>
    <Signer ID="ID_SIGNER_WHQL_FLIGHT_SHA2_USER" Name="Microsoft Flighting Root 2014 WHQL EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_WHQL" /></Signer>
    <Signer ID="ID_SIGNER_STORE" Name="Microsoft MarketPlace PCA 2011"><CertRoot Type="TBS" Value="FC9EDE3DCCA09186B2D3BF9B738A2050CB1A554DA2DCADB55F3F72EE17721378" /><CertEKU ID="ID_EKU_STORE" /></Signer>
    <Signer ID="ID_SIGNER_STORE_FLIGHT_ROOT" Name="Microsoft Flighting Root 2014 Store EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_STORE" /></Signer>
    <Signer ID="ID_SIGNER_RT_PRODUCTION" Name="Microsoft Product Root 2010 RT EKU"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_RT_EXT" /></Signer>
    <Signer ID="ID_SIGNER_RT_FLIGHT" Name="Microsoft Flighting Root 2014 RT EKU"><CertRoot Type="Wellknown" Value="0E" /><CertEKU ID="ID_EKU_RT_EXT" /></Signer>
    <Signer ID="ID_SIGNER_RT_STANDARD" Name="Microsoft Standard Root 2011 RT EKU"><CertRoot Type="Wellknown" Value="07" /><CertEKU ID="ID_EKU_RT_EXT" /></Signer>
    <Signer ID="ID_SIGNER_TEST2010" Name="MincryptKnownRootMicrosoftTestRoot2010"><CertRoot Type="Wellknown" Value="0A" /></Signer>
    <Signer ID="ID_SIGNER_TEST2010_USER" Name="MincryptKnownRootMicrosoftTestRoot2010"><CertRoot Type="Wellknown" Value="0A" /></Signer>
    <Signer ID="ID_SIGNER_DRM" Name="MincryptKnownRootMicrosoftDMDRoot2005"><CertRoot Type="Wellknown" Value="0C" /></Signer>
    <Signer ID="ID_SIGNER_DCODEGEN" Name="MincryptKnownRootMicrosoftProductRoot2010"><CertRoot Type="Wellknown" Value="06" /><CertEKU ID="ID_EKU_DCODEGEN" /></Signer>
    <Signer ID="ID_SIGNER_AM" Name="MincryptKnownRootMicrosoftStandardRoot2011"><CertRoot Type="Wellknown" Value="07" /><CertEKU ID="ID_EKU_AM" /></Signer>
    <Signer ID="ID_SIGNER_MICROSOFT_REFRESH_POLICY" Name="Microsoft Code Signing PCA 2011">
      <CertRoot Type="TBS" Value="F6F717A43AD9ABDDC8CEFDDE1C505462535E7D1307E630F9544A2D14FE8BF26E" />
      <CertPublisher Value="Microsoft Corporation" />
      <FileAttribRef RuleID="ID_FILEATTRIB_REFRESH_POLICY" />
    </Signer>
  </Signers>
  <SigningScenarios>
    <SigningScenario Value="131" ID="ID_SIGNINGSCENARIO_KMCI" FriendlyName="Kernel Mode Signing Scenario">
      <ProductSigners>
        <AllowedSigners>
          <AllowedSigner SignerId="ID_SIGNER_WINDOWS_PRODUCTION" />
          <AllowedSigner SignerId="ID_SIGNER_ELAM_PRODUCTION" />
          <AllowedSigner SignerId="ID_SIGNER_HAL_PRODUCTION" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_SHA2" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_SHA1" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_MD5" />
          <AllowedSigner SignerId="ID_SIGNER_WINDOWS_FLIGHT_ROOT" />
          <AllowedSigner SignerId="ID_SIGNER_ELAM_FLIGHT" />
          <AllowedSigner SignerId="ID_SIGNER_HAL_FLIGHT" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_FLIGHT_SHA2" />
          <AllowedSigner SignerId="ID_SIGNER_TEST2010" />
        </AllowedSigners>
      </ProductSigners>
    </SigningScenario>
    <SigningScenario Value="12" ID="ID_SIGNINGSCENARIO_UMCI" FriendlyName="User Mode Signing Scenario">
      <ProductSigners>
        <AllowedSigners>
          <AllowedSigner SignerId="ID_SIGNER_WINDOWS_PRODUCTION_USER" />
          <AllowedSigner SignerId="ID_SIGNER_ELAM_PRODUCTION_USER" />
          <AllowedSigner SignerId="ID_SIGNER_HAL_PRODUCTION_USER" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_SHA2_USER" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_SHA1_USER" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_MD5_USER" />
          <AllowedSigner SignerId="ID_SIGNER_WINDOWS_FLIGHT_ROOT_USER" />
          <AllowedSigner SignerId="ID_SIGNER_ELAM_FLIGHT_USER" />
          <AllowedSigner SignerId="ID_SIGNER_HAL_FLIGHT_USER" />
          <AllowedSigner SignerId="ID_SIGNER_WHQL_FLIGHT_SHA2_USER" />
          <AllowedSigner SignerId="ID_SIGNER_STORE" />
          <AllowedSigner SignerId="ID_SIGNER_STORE_FLIGHT_ROOT" />
          <AllowedSigner SignerId="ID_SIGNER_RT_PRODUCTION" />
          <AllowedSigner SignerId="ID_SIGNER_DRM" />
          <AllowedSigner SignerId="ID_SIGNER_DCODEGEN" />
          <AllowedSigner SignerId="ID_SIGNER_AM" />
          <AllowedSigner SignerId="ID_SIGNER_RT_FLIGHT" />
          <AllowedSigner SignerId="ID_SIGNER_RT_STANDARD" />
          <AllowedSigner SignerId="ID_SIGNER_MICROSOFT_REFRESH_POLICY" />
          <AllowedSigner SignerId="ID_SIGNER_TEST2010_USER" />
        </AllowedSigners>
      </ProductSigners>
    </SigningScenario>
  </SigningScenarios>
  <UpdatePolicySigners />
  <SupplementalPolicySigners />
  <CiSigners>
    <CiSigner SignerId="ID_SIGNER_STORE" />
  </CiSigners>
  <HvciOptions>0</HvciOptions>
  <Settings>
    <Setting Provider="PolicyInfo" Key="Information" ValueName="Name">
      <Value><String>DefaultPipaSecureBootEnforced</String></Value>
    </Setting>
    <Setting Provider="PolicyInfo" Key="Information" ValueName="Id">
      <Value><String>021226</String></Value>
    </Setting>
  </Settings>
</SiPolicy>
"@ | Set-Content -Path $BaseXml -Encoding UTF8

# Use ConfigCI Add-SignerRule so Microsoft computes exact TBS hashes automatically
Write-Host "Adding custom PipaSB signers to SiPolicy.xml..."
Add-SignerRule -FilePath $BaseXml -CertificatePath (Join-Path $PublicDir "PipaSB-KEK.cer") -Kernel -User -Update -Supplemental
foreach ($kCert in @("PipaSB-RootPK.cer", "PipaSB-Root.cer", "PipaSB-CA.cer", "PipaSB-PCA.cer", "PipaSB-KMCI.cer")) {
    Add-SignerRule -FilePath $BaseXml -CertificatePath (Join-Path $PublicDir $kCert) -Kernel -User
}
Add-SignerRule -FilePath $BaseXml -CertificatePath (Join-Path $PublicDir "PipaSB-UMCI.cer") -User

# Ensure PipaSB-KEK, PipaSB-KMCI, and PipaSB-UMCI are also registered in CiSigners
[xml]$polXml = Get-Content -Path $BaseXml
$ns = New-Object System.Xml.XmlNamespaceManager($polXml.NameTable)
$ns.AddNamespace("p", "urn:schemas-microsoft-com:sipolicy")
$ciSignersNode = $polXml.SelectSingleNode("//p:CiSigners", $ns)
$existingCi = @($ciSignersNode.ChildNodes | ForEach-Object { $_.GetAttribute("SignerId") })
foreach ($sNode in $polXml.SelectNodes("//p:Signers/p:Signer", $ns)) {
    $sid = $sNode.GetAttribute("ID")
    $sname = $sNode.GetAttribute("Name")
    if (($sname -match "PipaSB") -and ($sname -match "KEK|KMCI|UMCI") -and ($existingCi -notcontains $sid)) {
        $el = $polXml.CreateElement("CiSigner", "urn:schemas-microsoft-com:sipolicy")
        $el.SetAttribute("SignerId", $sid)
        $ciSignersNode.AppendChild($el) | Out-Null
    }
}
$polXml.Save($BaseXml)

# Compile SiPolicy.xml -> SiPolicy.bin and sign with PipaSB-KEK -> SiPolicy.p7b (OID 1.3.6.1.4.1.311.79.1)
$SiPolicyBin = Join-Path $OutDir "SiPolicy.bin"
ConvertFrom-CIPolicy -XmlFilePath $BaseXml -BinaryFilePath $SiPolicyBin | Out-Null

$KekPfx = Join-Path $PrivateDir "PipaSB-KEK.pfx"
& $SignTool sign /v /f $KekPfx /p $PfxPass /p7 $OutDir /p7co "1.3.6.1.4.1.311.79.1" /fd sha256 $SiPolicyBin
if ($LASTEXITCODE -ne 0) { throw "signtool failed signing SiPolicy.bin" }

$SiPolicyP7b = Join-Path $OutDir "SiPolicy.p7b"
Copy-Item -Path "$SiPolicyBin.p7" -Destination $SiPolicyP7b -Force
Remove-Item -Path "$SiPolicyBin.p7", $SiPolicyBin -Force
Write-Host "Built and signed SiPolicy.p7b ($((Get-Item $SiPolicyP7b).Length) bytes)"

# 2. Re-sign embedded binaries in custom Pipa drivers & SSDE, then re-sign ALL .cat files with PipaSB-KMCI
$KmciPfx = Join-Path $PrivateDir "PipaSB-KMCI.pfx"

$CustomDirs = @(
    (Join-Path $DriversDir "components\Devices\Pipa"),
    (Join-Path $DriversDir "components\ANYSOC\Support\Desktop\SUPPORT.DESKTOP.BASE\Signature\SSDE")
)
$SysCount = 0
foreach ($dir in $CustomDirs) {
    if (-not (Test-Path $dir)) { continue }
    $bins = Get-ChildItem -Path $dir -Recurse -File | Where-Object { $_.Extension -in @(".sys", ".dll") }
    foreach ($b in $bins) {
        & $SignTool sign /fd sha256 /f $KmciPfx /p $PfxPass $b.FullName | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "signtool failed signing $($b.FullName)" }
        $SysCount++
    }
}
Write-Host "Re-signed $SysCount custom Pipa/SSDE .sys/.dll binaries with PipaSB-KMCI"

$Cats = Get-ChildItem -Path (Join-Path $DriversDir "components") -Recurse -Filter "*.cat" -File
$CatCount = 0
foreach ($cat in $Cats) {
    & $SignTool sign /fd sha256 /f $KmciPfx /p $PfxPass $cat.FullName | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "signtool failed signing catalog $($cat.FullName)" }
    $CatCount++
}
Write-Host "Re-signed $CatCount catalog (.cat) files with PipaSB-KMCI"

# Verify sample signatures chain cleanly to PipaSB-Root
$VerifySamples = @(
    (Join-Path $DriversDir "components\ANYSOC\Support\Desktop\SUPPORT.DESKTOP.BASE\Signature\SSDE\ssde.cat"),
    (Join-Path $DriversDir "components\Devices\Pipa\Platform\Drivers\SOC\PEP\qcpep.cat")
)
foreach ($vs in $VerifySamples) {
    if (Test-Path $vs) {
        $sig = Get-AuthenticodeSignature -FilePath $vs
        Write-Host "Verify $vs -> Status=$($sig.Status) Signer=$($sig.SignerCertificate.Subject)"
        if ($sig.Status -ne "Valid") {
            throw "Signature verification failed for $vs : $($sig.StatusMessage)"
        }
    }
}

# 3. Export offline registry file (PipaSB_RootCA.reg) for HKLM\OFFSW so Windows trusts PipaSB Root/CA/PCA/KMCI
function New-CertRegBlob {
    param([byte[]]$DerBytes)
    $sha1 = [System.Security.Cryptography.SHA1]::Create().ComputeHash($DerBytes)
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    # CERT_SHA1_HASH_PROP_ID (3)
    $bw.Write([uint32]3); $bw.Write([uint32]1); $bw.Write([uint32]$sha1.Length); $bw.Write($sha1)
    # CERT_DER_BLOB property (32)
    $bw.Write([uint32]32); $bw.Write([uint32]1); $bw.Write([uint32]$DerBytes.Length); $bw.Write($DerBytes)
    $bw.Flush()
    $hex = ($ms.ToArray() | ForEach-Object { $_.ToString("x2") }) -join ","
    $tp = ($sha1 | ForEach-Object { $_.ToString("X2") }) -join ""
    return @{ Thumbprint = $tp; Hex = $hex }
}

$RegLines = @("Windows Registry Editor Version 5.00", "")
$RootImports = @(
    @{ Store = "ROOT"; File = "PipaSB-Root.cer" },
    @{ Store = "ROOT"; File = "PipaSB-RootPK.cer" },
    @{ Store = "CA"; File = "PipaSB-CA.cer" },
    @{ Store = "CA"; File = "PipaSB-PCA.cer" },
    @{ Store = "TrustedPublisher"; File = "PipaSB-KMCI.cer" }
)
foreach ($item in $RootImports) {
    $der = [System.IO.File]::ReadAllBytes((Join-Path $PublicDir $item.File))
    $blob = New-CertRegBlob -DerBytes $der
    $RegLines += "[HKEY_LOCAL_MACHINE\OFFSW\Microsoft\SystemCertificates\$($item.Store)\Certificates\$($blob.Thumbprint)]"
    $RegLines += "`"Blob`"=hex:$($blob.Hex)"
    $RegLines += ""
}
$DriverCertDir = Join-Path $DriversDir "Cert"
New-Item -ItemType Directory -Force -Path $DriverCertDir | Out-Null
$RegPath = Join-Path $DriverCertDir "PipaSB_RootCA.reg"
[System.IO.File]::WriteAllLines($RegPath, $RegLines, [System.Text.Encoding]::Unicode)

# Copy public certs into driver Cert/ (NO private keys)
foreach ($pubFile in @("PipaSB-Root.cer", "PipaSB-RootPK.cer", "PipaSB-KEK.cer", "PipaSB-CA.cer", "PipaSB-PCA.cer", "PipaSB-KMCI.cer", "PipaSB-UMCI.cer", "cert_thumbprints.txt")) {
    Copy-Item -Path (Join-Path $PublicDir $pubFile) -Destination (Join-Path $DriverCertDir $pubFile) -Force
}

Write-Host "Custom PipaSB signing & SiPolicy generation completed cleanly."
