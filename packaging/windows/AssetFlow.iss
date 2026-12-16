#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif

#define AppName "Asset Flow"
#define AppExeName "asset_flow_flutter.exe"
#define AppPublisher "Asset Flow"

[Setup]
AppId={{8D49E2C1-7C86-4F53-A6B4-2F9D8A6C17E1}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\\Asset Flow
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
OutputDir=..\\..\\dist
OutputBaseFilename=AssetFlow-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
PrivilegesRequired=admin
Uninstallable=yes
CloseApplications=yes
RestartApplications=no
SetupLogging=yes
UninstallDisplayIcon={app}\\{#AppExeName}
VersionInfoVersion=1.0.0.0
VersionInfoProductName={#AppName}
VersionInfoCompany={#AppPublisher}
LicenseFile=..\\..\\LICENSE

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional shortcuts:"

[Files]
Source: "..\\..\\build\\windows\\x64\\runner\\Release\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\\Asset Flow"; Filename: "{app}\\{#AppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\\Asset Flow"; Filename: "{app}\\{#AppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\\{#AppExeName}"; Parameters: "{code:GetLaunchParameters}"; Description: "Launch Asset Flow"; Flags: postinstall nowait skipifsilent

[Code]
var
  DataChoicePage: TWizardPage;
  KeepDataRadio: TNewRadioButton;
  DeleteDataRadio: TNewRadioButton;

procedure InitializeWizard;
var
  InfoLabel: TNewStaticText;
begin
  DataChoicePage := CreateCustomPage(
    wpSelectDir,
    'البيانات السابقة',
    'اختر كيفية التعامل مع بيانات Asset Flow الموجودة على هذا الجهاز'
  );

  KeepDataRadio := TNewRadioButton.Create(DataChoicePage);
  KeepDataRadio.Parent := DataChoicePage.Surface;
  KeepDataRadio.Left := ScaleX(0);
  KeepDataRadio.Top := ScaleY(12);
  KeepDataRadio.Width := DataChoicePage.SurfaceWidth;
  KeepDataRadio.Height := ScaleY(36);
  KeepDataRadio.Caption := 'الاحتفاظ بالبيانات القديمة (موصى به)';
  KeepDataRadio.Checked := True;

  DeleteDataRadio := TNewRadioButton.Create(DataChoicePage);
  DeleteDataRadio.Parent := DataChoicePage.Surface;
  DeleteDataRadio.Left := ScaleX(0);
  DeleteDataRadio.Top := ScaleY(58);
  DeleteDataRadio.Width := DataChoicePage.SurfaceWidth;
  DeleteDataRadio.Height := ScaleY(48);
  DeleteDataRadio.Caption := 'حذف البيانات القديمة والبدء من الصفر';

  InfoLabel := TNewStaticText.Create(DataChoicePage);
  InfoLabel.Parent := DataChoicePage.Surface;
  InfoLabel.Left := ScaleX(0);
  InfoLabel.Top := ScaleY(122);
  InfoLabel.Width := DataChoicePage.SurfaceWidth;
  InfoLabel.Height := ScaleY(82);
  InfoLabel.AutoSize := False;
  InfoLabel.WordWrap := True;
  InfoLabel.Caption :=
    'الاحتفاظ: يحدّث ملفات البرنامج دون المساس بقاعدة البيانات أو المرفقات أو مفاتيح التشفير. ' +
    'الحذف: يمسح بيانات Asset Flow المحلية ومفاتيحها، ثم يتيح إنشاء مدير جديد. ' +
    'لا يمكن التراجع عن الحذف.';
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if (CurPageID = DataChoicePage.ID) and DeleteDataRadio.Checked then
    Result := MsgBox(
      'تحذير: سيتم حذف قاعدة البيانات المحلية والموظفين والأجهزة والعهد والمرفقات ومفاتيح التشفير. لا يمكن التراجع. هل تريد المتابعة؟',
      mbConfirmation, MB_YESNO
    ) = IDYES;
end;

function GetLaunchParameters(Param: string): string;
begin
  Result := '';
  if DeleteDataRadio.Checked then
    Result := '--reset-local-data';
end;
