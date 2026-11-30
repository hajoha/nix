# autounattend.xml for an unattended Windows 11 install on the virtio VM.
# Setup finds it at the root of the setup ISO; drivers are loaded from that
# ISO's \drivers (its drive letter isn't fixed, hence D: to H:).
{ lib, cfg }:
let
  esc = lib.escapeXML;
  arch = ''processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"'';

  password = ''
    <Password>
      <Value>${esc cfg.user.password}</Value>
      <PlainText>true</PlainText>
    </Password>'';

  driverPaths = lib.concatImapStrings (i: letter: ''
    <PathAndCredentials wcm:action="add" wcm:keyValue="${toString i}">
      <Path>${letter}:\drivers</Path>
    </PathAndCredentials>
  '') [ "D" "E" "F" "G" "H" ];

  productKey = lib.optionalString (cfg.install.productKey != null) ''
    <ProductKey>
      <Key>${esc cfg.install.productKey}</Key>
      <WillShowUI>OnError</WillShowUI>
    </ProductKey>'';

  intl = component: ''
    <component name="${component}" ${arch}>
      <InputLocale>${esc cfg.locale.input}</InputLocale>
      <SystemLocale>${esc cfg.locale.ui}</SystemLocale>
      <UILanguage>${esc cfg.locale.ui}</UILanguage>
      <UserLocale>${esc cfg.locale.user}</UserLocale>
    </component>'';
in
''
  <?xml version="1.0" encoding="utf-8"?>
  <unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
    <settings pass="windowsPE">
      <component name="Microsoft-Windows-International-Core-WinPE" ${arch}>
        <SetupUILanguage>
          <UILanguage>${esc cfg.locale.ui}</UILanguage>
        </SetupUILanguage>
        <InputLocale>${esc cfg.locale.input}</InputLocale>
        <SystemLocale>${esc cfg.locale.ui}</SystemLocale>
        <UILanguage>${esc cfg.locale.ui}</UILanguage>
        <UserLocale>${esc cfg.locale.user}</UserLocale>
      </component>
      <component name="Microsoft-Windows-PnpCustomizationsWinPE" ${arch}>
        <DriverPaths>
          ${driverPaths}
        </DriverPaths>
      </component>
      <component name="Microsoft-Windows-Setup" ${arch}>
        <DiskConfiguration>
          <Disk wcm:action="add">
            <DiskID>0</DiskID>
            <WillWipeDisk>true</WillWipeDisk>
            <CreatePartitions>
              <CreatePartition wcm:action="add">
                <Order>1</Order>
                <Type>EFI</Type>
                <Size>100</Size>
              </CreatePartition>
              <CreatePartition wcm:action="add">
                <Order>2</Order>
                <Type>MSR</Type>
                <Size>16</Size>
              </CreatePartition>
              <CreatePartition wcm:action="add">
                <Order>3</Order>
                <Type>Primary</Type>
                <Extend>true</Extend>
              </CreatePartition>
            </CreatePartitions>
            <ModifyPartitions>
              <ModifyPartition wcm:action="add">
                <Order>1</Order>
                <PartitionID>1</PartitionID>
                <Format>FAT32</Format>
                <Label>System</Label>
              </ModifyPartition>
              <ModifyPartition wcm:action="add">
                <Order>2</Order>
                <PartitionID>3</PartitionID>
                <Format>NTFS</Format>
                <Label>Windows</Label>
                <Letter>C</Letter>
              </ModifyPartition>
            </ModifyPartitions>
          </Disk>
        </DiskConfiguration>
        <ImageInstall>
          <OSImage>
            <InstallFrom>
              <MetaData wcm:action="add">
                <Key>/IMAGE/NAME</Key>
                <Value>${esc cfg.install.edition}</Value>
              </MetaData>
            </InstallFrom>
            <InstallTo>
              <DiskID>0</DiskID>
              <PartitionID>3</PartitionID>
            </InstallTo>
          </OSImage>
        </ImageInstall>
        <UserData>
          ${productKey}
          <AcceptEula>true</AcceptEula>
        </UserData>
      </component>
    </settings>

    <settings pass="specialize">
      <component name="Microsoft-Windows-Shell-Setup" ${arch}>
        <ComputerName>${esc (lib.toUpper cfg.name)}</ComputerName>
        <TimeZone>${esc cfg.locale.timeZone}</TimeZone>
      </component>
      <component name="Microsoft-Windows-Deployment" ${arch}>
        <RunSynchronous>
          <RunSynchronousCommand wcm:action="add">
            <Order>1</Order>
            <Path>reg.exe add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f</Path>
          </RunSynchronousCommand>
          <RunSynchronousCommand wcm:action="add">
            <Order>2</Order>
            <Path>reg.exe add HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent /v DisableWindowsConsumerFeatures /t REG_DWORD /d 1 /f</Path>
          </RunSynchronousCommand>
        </RunSynchronous>
      </component>
    </settings>

    <settings pass="oobeSystem">
      ${intl "Microsoft-Windows-International-Core"}
      <component name="Microsoft-Windows-Shell-Setup" ${arch}>
        <OOBE>
          <HideEULAPage>true</HideEULAPage>
          <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
          <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
          <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
          <HideLocalAccountScreen>true</HideLocalAccountScreen>
          <ProtectYourPC>3</ProtectYourPC>
        </OOBE>
        <UserAccounts>
          <LocalAccounts>
            <LocalAccount wcm:action="add">
              <Name>${esc cfg.user.name}</Name>
              <Group>Administrators</Group>
              ${password}
            </LocalAccount>
          </LocalAccounts>
        </UserAccounts>
        <AutoLogon>
          <Enabled>true</Enabled>
          <Username>${esc cfg.user.name}</Username>
          <LogonCount>9999999</LogonCount>
          ${password}
        </AutoLogon>
        <FirstLogonCommands>
          <SynchronousCommand wcm:action="add">
            <Order>1</Order>
            <Description>VM guest tools and cleanup from the setup ISO</Description>
            <CommandLine>cmd.exe /c for %d in (D E F G H) do @if exist %d:\setup\firstlogon.ps1 powershell.exe -NoProfile -ExecutionPolicy Bypass -File %d:\setup\firstlogon.ps1</CommandLine>
          </SynchronousCommand>
        </FirstLogonCommands>
      </component>
    </settings>
  </unattend>
''
