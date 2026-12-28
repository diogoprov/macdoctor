#!/bin/sh
# Monta dist/MacDoctor.app para uso neste Mac (assinatura avulsa, sem notarização).
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product MacDoctorApp
BIN=$(swift build -c release --show-bin-path)
APP=dist/MacDoctor.app

rm -rf dist/MacDoctor.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/MacDoctorApp" "$APP/Contents/MacOS/MacDoctor"
cp -R "$BIN/MacDoctor_MacDoctorCore.bundle" "$APP/Contents/Resources/"
# O actool só vem no Xcode completo; sem ele, o app é montado com o ícone genérico.
if xcrun --find actool >/dev/null 2>&1; then
    xcrun actool Resources/AppIcon.icon --compile "$APP/Contents/Resources" --app-icon AppIcon \
        --platform macosx --minimum-deployment-target 13.0 \
        --output-partial-info-plist "$BIN/AppIcon.plist" --errors --warnings >/dev/null
else
    echo "Aviso: sem o Xcode completo, o app fica sem o ícone." >&2
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>io.github.diogoprov.macdoctor</string>
    <key>CFBundleName</key><string>MacDoctor</string>
    <key>CFBundleExecutable</key><string>MacDoctor</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleDevelopmentRegion</key><string>pt-BR</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSDownloadsFolderUsageDescription</key><string>O MacDoctor mede o tamanho da pasta Downloads. Nada é alterado sem você confirmar.</string>
    <key>NSDesktopFolderUsageDescription</key><string>O MacDoctor mede o tamanho da Mesa. Nada é alterado sem você confirmar.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>O MacDoctor mede o tamanho da pasta Documentos. Nada é alterado sem você confirmar.</string>
    <key>NSRemovableVolumesUsageDescription</key><string>O MacDoctor mede o tamanho das pastas em discos externos. Nada é alterado sem você confirmar.</string>
    <key>NSNetworkVolumesUsageDescription</key><string>O MacDoctor mede o tamanho das pastas em discos de rede. Nada é alterado sem você confirmar.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Pronto: $PWD/$APP"
