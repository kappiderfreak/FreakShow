# SPDX-License-Identifier: GPL-2.0-or-later
# Inspect export names without loading a DLL or running its initialization code.
function Get-FreakShowPeExports {
  param([Parameter(Mandatory = $true)][string]$Path)
  $bytes = [IO.File]::ReadAllBytes($Path)
  if ($bytes.Length -lt 64 -or [BitConverter]::ToUInt16($bytes, 0) -ne 0x5a4d) {
    throw "Not a PE binary: $Path"
  }
  $pe = [BitConverter]::ToInt32($bytes, 0x3c)
  if ($pe -lt 64 -or $pe + 24 -gt $bytes.Length -or [BitConverter]::ToUInt32($bytes, $pe) -ne 0x4550) {
    throw "Invalid PE header: $Path"
  }
  $machine = [BitConverter]::ToUInt16($bytes, $pe + 4)
  $sectionCount = [BitConverter]::ToUInt16($bytes, $pe + 6)
  $optionalSize = [BitConverter]::ToUInt16($bytes, $pe + 20)
  $optional = $pe + 24
  $magic = [BitConverter]::ToUInt16($bytes, $optional)
  $directoryOffset = if ($magic -eq 0x20b) { 112 } elseif ($magic -eq 0x10b) { 96 } else { throw "Unknown PE format: $Path" }
  $sections = @()
  for ($i = 0; $i -lt $sectionCount; $i++) {
    $section = $optional + $optionalSize + $i * 40
    $sections += [pscustomobject]@{
      rva = [BitConverter]::ToUInt32($bytes, $section + 12)
      size = [Math]::Max([BitConverter]::ToUInt32($bytes, $section + 8), [BitConverter]::ToUInt32($bytes, $section + 16))
      raw = [BitConverter]::ToUInt32($bytes, $section + 20)
    }
  }
  $resolveRva = {
    param([uint32]$Rva)
    foreach ($section in $sections) {
      if ($Rva -ge $section.rva -and $Rva -lt ([long]$section.rva + $section.size)) {
        $offset = [long]$section.raw + $Rva - $section.rva
        if ($offset -ge $bytes.Length) { throw "PE RVA outside file: $Path" }
        return [int]$offset
      }
    }
    throw "Unmapped PE RVA: $Path"
  }
  $exportRva = [BitConverter]::ToUInt32($bytes, $optional + $directoryOffset)
  $names = @()
  if ($exportRva) {
    $exports = & $resolveRva $exportRva
    $count = [BitConverter]::ToUInt32($bytes, $exports + 24)
    $table = & $resolveRva ([BitConverter]::ToUInt32($bytes, $exports + 32))
    for ($i = 0; $i -lt $count; $i++) {
      $start = & $resolveRva ([BitConverter]::ToUInt32($bytes, $table + $i * 4))
      $end = $start
      while ($end -lt $bytes.Length -and $bytes[$end]) { $end++ }
      if ($end -eq $bytes.Length) { throw "Unterminated PE export: $Path" }
      $names += [Text.Encoding]::ASCII.GetString($bytes, $start, $end - $start)
    }
  }
  [pscustomobject]@{ machine = $machine; exports = $names }
}
