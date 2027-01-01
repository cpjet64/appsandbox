# Run in an x64 Visual Studio 2022 Developer PowerShell with the v143 toolset.
# The test uses a private desktop and never injects input into a running VM.
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath "$PSScriptRoot\..\..").Path
$previousPath = $env:Path
Push-Location -LiteralPath $root
try {
    $buildArgs = '/t:Build', '/p:Configuration=Release', '/p:Platform=x64',
                 "/p:SolutionDir=$root\", '/nr:false', '/nologo', '/v:quiet'
    foreach ($project in 'AppSandboxCore.vcxproj', 'tools\agent\appsandbox-input.vcxproj', 'AppSandbox.vcxproj') {
        & MSBuild.exe $project @buildArgs
        if ($LASTEXITCODE) { exit $LASTEXITCODE }
    }

    $output = 'obj\mouse-buttons-test'
    [void][IO.Directory]::CreateDirectory((Join-Path $root $output))
    # Link the same dependencies as the viewer. The test provides the entry point
    # and compiles the two window handlers directly to exercise their private state.
    $project = [xml](Get-Content -LiteralPath 'AppSandbox.vcxproj' -Raw)
    $objects = foreach ($source in $project.Project.ItemGroup.ClCompile.Include) {
        if (!$source) { continue }
        $name = [IO.Path]::GetFileNameWithoutExtension($source)
        if ($name -notin 'main', 'vm_display_idd', 'agent_overlay') { "obj\Release\$name.obj" }
    }
    $sources = 'tests\windows\mouse_buttons_viewer.c', 'tests\windows\mouse_buttons_guest.c',
               'tests\windows\mouse_buttons_overlay.c'
    & cl.exe /nologo /std:c11 /O2 /Gy /MT /DUNICODE /D_UNICODE /Isrc /Isrc/core /Isrc/app_win `
        /Isrc/backend_win /Ivendor/webview2 @sources "/Fo$output\" "/Fe$output\mouse-buttons-test.exe" `
        /link /LTCG /OPT:REF /INCREMENTAL:NO @objects obj/Release/core/input_router.obj `
        obj/appsandbox-input/Release/asb_transport.obj bin/Release/appsandbox_core.lib gameinput.lib `
        cfgmgr32.lib comdlg32.lib d3d11.lib dxgi.lib d3dcompiler.lib dxguid.lib ole32.lib user32.lib `
        gdi32.lib shell32.lib advapi32.lib oleaut32.lib uuid.lib
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
    $env:Path = "$root\bin\Release;$previousPath"
    & "$root\$output\mouse-buttons-test.exe"
    exit $LASTEXITCODE
} finally {
    $env:Path = $previousPath
    Pop-Location
}
