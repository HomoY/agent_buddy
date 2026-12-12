#!/bin/bash
# Packs the Agent Buddy Selection extension (Extensions/vscode-selection) into
# a .vsix that VS Code, Cursor, Windsurf and VSCodium install:
#   scripts/make-vscode-extension.sh [OUT]   default build/agent-buddy-selection.vsix
#   code --install-extension build/agent-buddy-selection.vsix
# A .vsix is a zip with a manifest, as `vsce package` writes it; no npm needed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/Extensions/vscode-selection"
OUT="${1:-$ROOT/build/agent-buddy-selection.vsix}"
case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac

field() { plutil -extract "$1" raw -o - "$SOURCE/package.json"; }
NAME="$(field name)"
PUBLISHER="$(field publisher)"
VERSION="$(field version)"
DISPLAY="$(field displayName)"
DESCRIPTION="$(field description)"
ENGINE="$(field engines.vscode)"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/extension"
cp "$SOURCE/package.json" "$SOURCE/extension.js" "$SOURCE/README.md" "$STAGE/extension/"
cp "$ROOT/LICENSE" "$STAGE/extension/LICENSE.txt"

cat > "$STAGE/[Content_Types].xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension=".json" ContentType="application/json"/><Default Extension=".js" ContentType="application/javascript"/><Default Extension=".md" ContentType="text/markdown"/><Default Extension=".txt" ContentType="text/plain"/><Default Extension=".vsixmanifest" ContentType="text/xml"/></Types>
XML

cat > "$STAGE/extension.vsixmanifest" <<XML
<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011" xmlns:d="http://schemas.microsoft.com/developer/vsx-schema-design/2011">
  <Metadata>
    <Identity Language="en-US" Id="$NAME" Version="$VERSION" Publisher="$PUBLISHER" />
    <DisplayName>$DISPLAY</DisplayName>
    <Description xml:space="preserve">$DESCRIPTION</Description>
    <Tags></Tags>
    <Categories>Other</Categories>
    <GalleryFlags>Public</GalleryFlags>
    <Properties>
      <Property Id="Microsoft.VisualStudio.Code.Engine" Value="$ENGINE" />
      <Property Id="Microsoft.VisualStudio.Code.ExtensionDependencies" Value="" />
      <Property Id="Microsoft.VisualStudio.Code.ExtensionPack" Value="" />
      <Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="ui" />
      <Property Id="Microsoft.VisualStudio.Code.LocalizedLanguages" Value="" />
      <Property Id="Microsoft.VisualStudio.Services.GitHubFlavoredMarkdown" Value="true" />
    </Properties>
    <License>extension/LICENSE.txt</License>
  </Metadata>
  <Installation>
    <InstallationTarget Id="Microsoft.VisualStudio.Code" />
  </Installation>
  <Dependencies />
  <Assets>
    <Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" />
    <Asset Type="Microsoft.VisualStudio.Services.Content.Details" Path="extension/README.md" Addressable="true" />
    <Asset Type="Microsoft.VisualStudio.Services.Content.License" Path="extension/LICENSE.txt" Addressable="true" />
  </Assets>
</PackageManifest>
XML

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
(cd "$STAGE" && zip -q -X -r "$OUT" "[Content_Types].xml" extension.vsixmanifest extension)
echo "Made $OUT ($PUBLISHER.$NAME $VERSION)"
