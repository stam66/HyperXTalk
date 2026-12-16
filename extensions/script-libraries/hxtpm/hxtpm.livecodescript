script "com.hyperxtalk.library.hxtpm"
/*
Copyright (C) 2026 HyperXTalk

This file is part of HyperXTalk.

HyperXTalk is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public License v3 as published by the Free
Software Foundation.

HyperXTalk is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A
PARTICULAR PURPOSE. See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License along with
HyperXTalk. If not, see <http://www.gnu.org/licenses/>.
*/

-- ---------------------------------------------------------------------------
-- Script-local state
-- ---------------------------------------------------------------------------

-- The gallery every installation starts with. It is always source 1 and
-- cannot be removed.
constant kOfficialName = "HyperXTalk Gallery"
constant kOfficialURL = "https://stam66.github.io/hxtRegistry"

-- The list format this library reads (index.json's "schema").
constant kSchema = 2

-- A list is fetched again when it is older than this many seconds.
constant kListLifetime = 300

-- An install that has made no progress for this long is taken to be dead.
constant kJobTimeout = 600

-- The sources list. Loaded from disk on first use. Each element is an array
-- with keys: name, url or path, pinned (true for the official gallery).
local sSources

-- Lists already fetched, keyed by source name: ["entries"][id], ["time"].
local sLists

-- The install or update in progress, or empty. One runs at a time.
local sJob

-- The demo being fetched, or empty.
local sDemo

-- Callers waiting for a checksum, keyed by URL.
local sChecksums

-- ---------------------------------------------------------------------------
-- Extension lifecycle
-- ---------------------------------------------------------------------------

on extensionInitialize
   if the target is not me then
      pass extensionInitialize
   end if

   insert the script of me into back

   if the environment contains "development" then
      set the _ideoverride of me to true
   end if
end extensionInitialize

on extensionFinalize
   if the target is not me then
      pass extensionFinalize
   end if

   remove the script of me from back
end extensionFinalize

/**

Title: HyperXTalk Package Manager Library

Author: HyperXTalk

Type: library

Version: 2.0.0

Description:
Script library for installing, updating and removing the extensions, script
libraries and plugins listed in a HyperXTalk Gallery.

A gallery is a website with an index.json at its root, built from a registry
of entries (see the hxtRegistry repository). Each entry names its files, and
each file has a kind, a role and a SHA-256 checksum. The library has no window
of its own; any interface can sit on top of it.

What happens to a file depends on its kind and on the entry:

  extension     An .lce package. Installed through the IDE's extension manager
                and loaded at once.

  script        A script-only stack. In a plugin entry it goes into the user
                plugins folder. Otherwise it is a script library: it goes into
                its own folder in the user libraries folder and is loaded at
                once.

  entries with  Their script and other files go together into one folder in
  a package     the user extensions folder, named <package>.<version>. The IDE
                loads that folder the next time it starts.

Only files whose role is install are installed. Files whose role is optional
are installed as well when asked for. Files whose role is demo can be opened
with hxtpmOpenDemo and are never installed.

Every file is downloaded and checked against its checksum before anything is
changed, so a failed download leaves the installed version in place. Files
without a checksum are refused. Files from the official gallery must be hosted
on GitHub; files from a source you added must use https.

Several sources are supported. A source is a gallery's address or a local
folder that holds an index.json. The official gallery is always first and
cannot be removed. Sources are searched in order and the first one that lists
a package wins, unless a source is named.

The sources list is stored at:
   <UserLibraries>/.hxtpm/sources.json

The record of what has been installed is stored at:
   <UserLibraries>/.hxtpm/installed.json

Installing, updating, opening a demo and computing a checksum do not block.
The command returns at once and the calling object is sent a message when the
work is done. One install or update runs at a time.
Uninstalling and managing sources are synchronous and return empty, or an
error message, in the result.

Usage example:
```
   -- List what the sources offer
   put hxtpmAvailable() into tAll
   repeat for each key tName in tAll
      put tName && tAll[tName]["version"] & return after field "packageList"
   end repeat

   -- Install the current version of a package
   hxtpmInstall "hxtsplitter"

   on hxtpmInstallComplete pName, pError, pRestartNeeded
      if pError is not empty then answer error pError
   end hxtpmInstallComplete

   -- Check what is installed
   put hxtpmInstalled() into tInstalled
   repeat for each key tName in tInstalled
      put tName && tInstalled[tName]["version"] & return after field "installedList"
   end repeat

   -- Update and uninstall
   hxtpmUpdate "hxtsplitter"

   hxtpmUninstall "hxtsplitter"
   if the result is not empty then answer error the result

   -- Manage sources
   hxtpmSourceAdd "Acme Corp", "https://acme.github.io/gallery"
   hxtpmSourceAdd "Local Dev", "/Users/me/dev/my-gallery/site"
   hxtpmSourceRemove "Acme Corp"
```

*/

-- ---------------------------------------------------------------------------
-- Public API - sources
-- ---------------------------------------------------------------------------

/**

Summary: Add a package source.

Parameters:
pName: A short name for the source, e.g. "Acme Corp".
pURLOrPath: The address of a gallery (e.g. "https://acme.github.io/gallery")
   or the absolute path of a local folder. Either must hold an index.json.

Description:
Reads the source's index.json to check that it is a gallery list this library
can read, then adds the source to the end of the list. The result is empty on
success or an error message on failure.

Example:
   hxtpmSourceAdd "Acme Corp", "https://acme.github.io/gallery"
   if the result is not empty then answer error the result

*/
command hxtpmSourceAdd pName, pURLOrPath
   if pName is empty or pURLOrPath is empty then
      return "Both a name and a URL or path are required"
   end if
   if the number of lines of pName > 1 or the number of lines of pURLOrPath > 1 then
      return "The name and the URL or path must each be one line"
   end if

   local tSources, i
   put _loadSources() into tSources
   repeat with i = 1 to the number of elements of tSources
      if tSources[i]["name"] is pName then
         return "A source named '" & pName & "' already exists"
      end if
   end repeat

   local tNewSource
   if pURLOrPath begins with "/" or char 2 of pURLOrPath is ":" then
      -- a local folder (Unix /... or Windows C:\...)
      if there is not a folder pURLOrPath then
         return "Local path does not exist: " & pURLOrPath
      end if
      put pURLOrPath into tNewSource["path"]
   else
      put pURLOrPath into tNewSource["url"]
   end if
   put pName into tNewSource["name"]

   local tIndex
   put _readIndex(_sourceBase(tNewSource)) into tIndex
   if tIndex is not an array then return tIndex

   put tNewSource into tSources[the number of elements of tSources + 1]
   put tSources into sSources
   _saveSources
   return empty
end hxtpmSourceAdd

/**

Summary: Remove a source that was added earlier.

Parameters:
pName: The name the source was given.

Description:
Removes the source from the list. The official gallery cannot be removed.
Packages that were installed from the source stay installed. The result is
empty on success or an error message on failure.

Example:
   hxtpmSourceRemove "Acme Corp"
   if the result is not empty then answer error the result

*/
command hxtpmSourceRemove pName
   local tSources, tKept, tFound, i
   put _loadSources() into tSources
   put false into tFound
   repeat with i = 1 to the number of elements of tSources
      if tSources[i]["name"] is pName then
         put true into tFound
         if tSources[i]["pinned"] is true then
            return "Cannot remove the pinned source '" & pName & "'"
         end if
      else
         put tSources[i] into tKept[the number of elements of tKept + 1]
      end if
   end repeat
   if not tFound then return "Source not found: " & pName

   put tKept into sSources
   delete variable sLists[pName]
   _saveSources
   return empty
end hxtpmSourceRemove

/**

Summary: Return the list of package sources.

Returns:
A numerically keyed array, in search order. Each element has name, url or
path, and pinned (true for the official gallery).

Example:
   put hxtpmSourceList() into tSources
   repeat with i = 1 to the number of elements of tSources
      put tSources[i]["name"] & return after field "sourceList"
   end repeat

*/
function hxtpmSourceList
   return _loadSources()
end hxtpmSourceList

/**

Summary: Forget the lists already fetched, so the next request reads them again.

Parameters:
pSourceName: The source to forget. Leave empty for all sources.

Description:
A source's list is kept for a few minutes after it is fetched. Call
hxtpmRefresh to make the next request fetch it again, for instance when the
user asks to check for updates.

Example:
   hxtpmRefresh
   put hxtpmAvailable() into tAll

*/
command hxtpmRefresh pSourceName
   if pSourceName is empty then
      put empty into sLists
   else
      delete variable sLists[pSourceName]
   end if
end hxtpmRefresh

-- ---------------------------------------------------------------------------
-- Public API - what is available
-- ---------------------------------------------------------------------------

/**

Summary: Return the packages a source offers.

Parameters:
pSourceName: The source to list. Leave empty for all sources; a package that
   several sources list is taken from the first.

Returns:
An array keyed by package name (the entry's id). Each element is the entry
as the gallery lists it (name, summary, type, author, repo, license, version,
platforms, minEngine, files, history and so on) with source added: the name of
the source it came from. Empty if no list could be read.

Example:
   put hxtpmAvailable() into tAll
   repeat for each key tName in tAll
      put tAll[tName]["name"] && tAll[tName]["version"] & return after field "packageList"
   end repeat

*/
function hxtpmAvailable pSourceName
   local tSources, tAll, tEntries, tName, i
   put _loadSources() into tSources
   repeat with i = 1 to the number of elements of tSources
      if pSourceName is not empty and tSources[i]["name"] is not pSourceName then next repeat
      put _sourceEntries(tSources[i]) into tEntries
      repeat for each key tName in tEntries
         if tAll[tName] is not an array then
            put tEntries[tName] into tAll[tName]
            put tSources[i]["name"] into tAll[tName]["source"]
         end if
      end repeat
   end repeat
   return tAll
end hxtpmAvailable

/**

Summary: Return what a source lists for one package.

Parameters:
pName: The package name.
pSourceName: The source to look in. Leave empty to search all sources in order.

Returns:
The entry as an array, with source added, or empty if no source lists it.

Example:
   put hxtpmInfo("hxtsplitter") into tInfo
   put tInfo["summary"] into field "summary"

*/
function hxtpmInfo pName, pSourceName
   return _findEntry(pName, pSourceName)
end hxtpmInfo

/**

Summary: Return the versions of a package that can be installed, newest first.

Parameters:
pName: The package name.
pSourceName: The source to look in. Leave empty to search all sources in order.

Returns:
A list of version strings, one per line, or empty if no source lists the
package.

Example:
   put hxtpmVersions("hxtnet") into field "versions"

*/
function hxtpmVersions pName, pSourceName
   local tEntry, tVersions, tSorted, tVersion, tPlaced, i
   put _findEntry(pName, pSourceName) into tEntry
   if tEntry is not an array then return empty
   put tEntry["version"] into tVersions
   repeat with i = 1 to the number of elements of tEntry["history"]
      put return & tEntry["history"][i]["version"] after tVersions
   end repeat

   -- newest first, comparing the parts as numbers
   repeat for each line tVersion in tVersions
      put false into tPlaced
      repeat with i = 1 to the number of lines of tSorted
         if hxtpmCompareVersions(tVersion, line i of tSorted) > 0 then
            put tVersion & return before line i of tSorted
            put true into tPlaced
            exit repeat
         end if
      end repeat
      if not tPlaced then
         if tSorted is empty then
            put tVersion into tSorted
         else
            put return & tVersion after tSorted
         end if
      end if
   end repeat
   return tSorted
end hxtpmVersions

/**

Summary: Return the current version of a package.

Parameters:
pName: The package name.
pSourceName: The source to look in. Leave empty to search all sources in order.

Returns:
The version string, or empty if no source lists the package.

Example:
   put hxtpmLatestVersion("hxtsplitter") into tLatest

*/
function hxtpmLatestVersion pName, pSourceName
   local tEntry
   put _findEntry(pName, pSourceName) into tEntry
   return tEntry["version"]
end hxtpmLatestVersion

/**

Summary: Compare two version strings part by part.

Parameters:
pA: A version string, e.g. "1.10.0".
pB: Another version string.

Returns:
1 if pA is the newer, -1 if pB is the newer, 0 if they are the same.

Description:
The parts between the dots are compared as numbers, so 1.10.0 is newer than
1.9.0. A part with a suffix (1.0.0-beta) is older than the same part without.

Example:
   if hxtpmCompareVersions(hxtpmLatestVersion(tName), hxtpmInstalledVersion(tName)) > 0 then
      put "Update available" into field "status"
   end if

*/
function hxtpmCompareVersions pA, pB
   local tCount, tNumA, tNumB, tRestA, tRestB, i
   set the itemDelimiter to "."
   put max(the number of items of pA, the number of items of pB) into tCount
   repeat with i = 1 to tCount
      put _versionPart(item i of pA, tRestA) into tNumA
      put _versionPart(item i of pB, tRestB) into tNumB
      if tNumA > tNumB then return 1
      if tNumA < tNumB then return -1
      if tRestA is not tRestB then
         if tRestA is empty then return 1
         if tRestB is empty then return -1
         if tRestA > tRestB then return 1
         return -1
      end if
   end repeat
   return 0
end hxtpmCompareVersions

-- ---------------------------------------------------------------------------
-- Public API - install, update, uninstall
-- ---------------------------------------------------------------------------

/**

Summary: Install a package.

Parameters:
pName: The package name.
pVersion: The version to install. Leave empty for the current version.
pSourceName: The source to install from. Leave empty to use the first source
   that lists the package.
pWithOptional: True to install the entry's optional files as well.

Description:
Downloads the package's files, checks each against its checksum, and only
then installs them. If the package is already installed, the installed version
is replaced once the new files have been checked.

hxtpmInstall returns at once. When the install has finished or failed, the
calling object is sent hxtpmInstallComplete with the package name, an error
message (empty on success) and true if the package will only load the next
time the IDE starts.

Example:
   hxtpmInstall "hxtsplitter"

   on hxtpmInstallComplete pName, pError, pRestartNeeded
      if pError is not empty then
         answer error pError
      else
         answer "Installed" && pName
      end if
   end hxtpmInstallComplete

*/
command hxtpmInstall pName, pVersion, pSourceName, pWithOptional
   local tCaller
   put the long id of the target into tCaller
   _begin pName, pVersion, pSourceName, (pWithOptional is true), tCaller, "hxtpmInstallComplete"
end hxtpmInstall

/**

Summary: Update an installed package to the current version.

Parameters:
pName: The package name.

Description:
Looks the package up in the source it was installed from, or in the other
sources if that one no longer lists it, and installs the current version in
place of the installed one. Optional files are installed again if they were
installed before. The installed version is only removed once the new files
have been downloaded and checked.

hxtpmUpdate returns at once. The calling object is sent hxtpmUpdateComplete
with the same parameters as hxtpmInstallComplete. If the package is already
at the current version the message is sent with an empty error.

Example:
   hxtpmUpdate "hxtsplitter"

   on hxtpmUpdateComplete pName, pError, pRestartNeeded
      if pError is not empty then answer error pError
   end hxtpmUpdateComplete

*/
command hxtpmUpdate pName
   local tCaller, tRecords, tEntry
   put the long id of the target into tCaller
   put _records() into tRecords
   if tRecords[pName] is not an array then
      _tell tCaller, "hxtpmUpdateComplete", pName, "Package not installed: " & pName
      exit hxtpmUpdate
   end if

   put _findEntry(pName, tRecords[pName]["source"]) into tEntry
   if tEntry is not an array then put _findEntry(pName) into tEntry
   if tEntry is not an array then
      _tell tCaller, "hxtpmUpdateComplete", pName, "No source lists " & pName
      exit hxtpmUpdate
   end if

   if hxtpmCompareVersions(tEntry["version"], tRecords[pName]["version"]) is 0 then
      _tell tCaller, "hxtpmUpdateComplete", pName, empty, false
      exit hxtpmUpdate
   end if

   _begin pName, empty, tEntry["source"], (tRecords[pName]["optional"] is true), tCaller, "hxtpmUpdateComplete"
end hxtpmUpdate

/**

Summary: Uninstall an installed package.

Parameters:
pName: The package name.

Description:
Removes everything hxtpm installed for the package: extensions are unloaded
and removed through the IDE's extension manager, script libraries are stopped
and their folders deleted, and plugin files are deleted. The result is empty
on success or an error message on failure.

Example:
   hxtpmUninstall "hxtsplitter"
   if the result is not empty then answer error the result

*/
command hxtpmUninstall pName
   local tRecords, tError
   if hxtpmBusy() is pName then
      return pName && "is being installed"
   end if
   put _records() into tRecords
   if tRecords[pName] is not an array then
      return "Package not installed: " & pName
   end if
   _removeItems tRecords[pName]["items"]
   put the result into tError
   delete variable tRecords[pName]
   _saveRecords tRecords
   return tError
end hxtpmUninstall

/**

Summary: Return the name of the package being installed or updated.

Returns:
The package name, or empty when nothing is in progress.

Example:
   if hxtpmBusy() is not empty then put "Installing" && hxtpmBusy() into field "status"

*/
function hxtpmBusy
   if sJob is an array and not _jobIsDead() then return sJob["name"]
   return empty
end hxtpmBusy

-- ---------------------------------------------------------------------------
-- Public API - what is installed
-- ---------------------------------------------------------------------------

/**

Summary: Return true if a package was installed by hxtpm.

Parameters:
pName: The package name.

Returns:
True or false. A package installed by hand is not counted.

Example:
   if hxtpmIsInstalled("hxtsplitter") then put "installed" into field "status"

*/
function hxtpmIsInstalled pName
   local tRecords
   put _records() into tRecords
   return tRecords[pName] is an array
end hxtpmIsInstalled

/**

Summary: Return the installed version of a package.

Parameters:
pName: The package name.

Returns:
The version string, or empty if hxtpm has not installed the package.

Example:
   put hxtpmInstalledVersion("hxtsplitter") into tVersion

*/
function hxtpmInstalledVersion pName
   local tRecords
   put _records() into tRecords
   return tRecords[pName]["version"]
end hxtpmInstalledVersion

/**

Summary: Return everything hxtpm has installed.

Returns:
An array keyed by package name. Each element has version, source (the name
of the source it came from), installed (the date, as YYYY-MM-DD), optional
(true if the optional files were installed) and items (what was put where).

Example:
   put hxtpmInstalled() into tPackages
   repeat for each key tName in tPackages
      put tName && tPackages[tName]["version"] & return after field "installedList"
   end repeat

*/
function hxtpmInstalled
   return _records()
end hxtpmInstalled

-- ---------------------------------------------------------------------------
-- Public API - demos and checksums
-- ---------------------------------------------------------------------------

/**

Summary: Download one of a package's demo stacks and open it.

Parameters:
pName: The package name.
pFileName: The name of the demo file, as the entry lists it.
pSourceName: The source to look in. Leave empty to search all sources in order.

Description:
The file must have the role demo. It is downloaded, checked against its
checksum, saved in the temporary folder and opened. Nothing is installed.

hxtpmOpenDemo returns at once. The calling object is sent hxtpmDemoComplete
with the package name, an error message (empty on success) and the file name.

Example:
   hxtpmOpenDemo "hxtsplitter", "demo.hyperxtalkscript"

   on hxtpmDemoComplete pName, pError, pFileName
      if pError is not empty then answer error pError
   end hxtpmDemoComplete

*/
command hxtpmOpenDemo pName, pFileName, pSourceName
   local tCaller, tEntry, tFile, tError, i
   put the long id of the target into tCaller
   put _findEntry(pName, pSourceName) into tEntry
   if tEntry is not an array then
      _tell tCaller, "hxtpmDemoComplete", pName, "No source lists " & pName, pFileName
      exit hxtpmOpenDemo
   end if
   put pFileName && "is not one of the demos of" && pName into tError
   repeat with i = 1 to the number of elements of tEntry["files"]
      put tEntry["files"][i] into tFile
      if tFile["name"] is pFileName and tFile["role"] is "demo" and tFile["kind"] is among the items of "script,stack" then
         put _checkFile(tFile, tEntry["source"]) into tError
         exit repeat
      end if
   end repeat
   if tError is not empty then
      _tell tCaller, "hxtpmDemoComplete", pName, tError, pFileName
      exit hxtpmOpenDemo
   end if

   put tFile into sDemo
   put pName into sDemo["package"]
   put tCaller into sDemo["caller"]
   unload URL tFile["url"]
   load URL tFile["url"] with message "hxtpmDemoLoaded"
end hxtpmOpenDemo

on hxtpmDemoLoaded pURL, pStatus
   local tDemo, tData, tFolder, tPath, tError, tThrown
   if sDemo is not an array or pURL is not sDemo["url"] then exit hxtpmDemoLoaded
   put sDemo into tDemo
   put empty into sDemo
   if pStatus is "cached" then put URL pURL into tData
   unload URL pURL

   if tData is empty then
      put tDemo["name"] && "could not be downloaded (" & pStatus & ")" into tError
   else if _sha256(tData) is not tDemo["sha256"] then
      put tDemo["name"] && "does not match its checksum, so it was not opened" into tError
   else
      put specialFolderPath("temporary") & "/hxtpm" into tFolder
      _ensureFolder tFolder
      put tFolder & "/" & tDemo["package"] into tFolder
      _ensureFolder tFolder
      put tFolder & "/" & tDemo["name"] into tPath
      put tData into URL ("binfile:" & tPath)
      try
         go stack tPath
         set the loc of stack tPath to the screenLoc
      catch tThrown
         if there is a stack tPath then
            put tDemo["name"] && "opened, but its script stopped with an error (" & line 1 of tThrown & \
                  "). It may need" && tDemo["package"] && "to be installed." into tError
         else
            put tDemo["name"] && "could not be opened:" && line 1 of tThrown into tError
         end if
      end try
   end if
   _tell tDemo["caller"], "hxtpmDemoComplete", tDemo["package"], tError, tDemo["name"]
end hxtpmDemoLoaded

/**

Summary: Compute the SHA-256 checksum of a file at a URL.

Parameters:
pURL: The file's download URL.

Description:
Downloads the file and hashes it in the same way the installer does. The
gallery's own tools fill in checksums for a registry; this command is for
checking one by hand.

hxtpmComputeChecksum returns at once. The calling object is sent
hxtpmChecksumComplete with the URL, the checksum as 64 hexadecimal digits
(empty on failure) and an error message (empty on success).

Example:
   hxtpmComputeChecksum "https://github.com/example/repo/releases/download/v1.0.0/mylib.hyperxtalkscript"

   on hxtpmChecksumComplete pURL, pChecksum, pError
      if pError is not empty then
         answer error pError
      else
         put pChecksum into field "checksum"
      end if
   end hxtpmChecksumComplete

*/
command hxtpmComputeChecksum pURL
   put the long id of the target into sChecksums[pURL]
   unload URL pURL
   load URL pURL with message "hxtpmChecksumLoaded"
end hxtpmComputeChecksum

on hxtpmChecksumLoaded pURL, pStatus
   local tCaller, tData
   if sChecksums[pURL] is empty then exit hxtpmChecksumLoaded
   put sChecksums[pURL] into tCaller
   delete variable sChecksums[pURL]
   if pStatus is "cached" then put URL pURL into tData
   unload URL pURL
   if not exists(tCaller) then exit hxtpmChecksumLoaded
   if tData is empty then
      dispatch "hxtpmChecksumComplete" to tCaller with pURL, empty, "Download failed:" && pStatus
   else
      dispatch "hxtpmChecksumComplete" to tCaller with pURL, _sha256(tData), empty
   end if
end hxtpmChecksumLoaded

-- ---------------------------------------------------------------------------
-- Private: sources
-- ---------------------------------------------------------------------------

-- Return the sources array, loading it from disk the first time.
private function _loadSources
   if sSources is an array then return sSources

   local tPath, tRaw, tParsed, tSources, tSource, tThrown, i
   put _defaultSources() into tSources
   put _sourcesFilePath() into tPath
   if there is a file tPath then
      put URL ("file:" & tPath) into tRaw
      try
         if tRaw is not empty then put JsonImport(tRaw) into tParsed
      catch tThrown
         put empty into tParsed
      end try
      -- the official gallery is always first, at its current address, whatever
      -- the file says. The pinned source left by hxtpm 1 pointed at a registry
      -- in a format this version cannot read, and is dropped.
      repeat with i = 1 to the number of elements of tParsed
         put tParsed[i] into tSource
         if tSource["name"] is empty or tSource["name"] is kOfficialName then next repeat
         if tSource["pinned"] is true then next repeat
         if tSource["url"] is empty and tSource["path"] is empty then next repeat
         put tSource into tSources[the number of elements of tSources + 1]
      end repeat
   end if
   put tSources into sSources
   return sSources
end _loadSources

private command _saveSources
   _ensureFolder revEnvironmentUserLibraries()
   _ensureFolder _dataFolder()
   put JsonExport(sSources) into URL ("file:" & _sourcesFilePath())
end _saveSources

private function _dataFolder
   return revEnvironmentUserLibraries() & "/.hxtpm"
end _dataFolder

private function _sourcesFilePath
   return _dataFolder() & "/sources.json"
end _sourcesFilePath

private function _defaultSources
   local tSources
   put kOfficialName into tSources[1]["name"]
   put kOfficialURL into tSources[1]["url"]
   put true into tSources[1]["pinned"]
   return tSources
end _defaultSources

-- The address a source's index.json hangs from: its url, or file:<path>.
private function _sourceBase pSource
   local tBase
   if pSource["url"] is not empty then
      put pSource["url"] into tBase
   else if pSource["path"] is not empty then
      put "file:" & pSource["path"] into tBase
   end if
   repeat while the last char of tBase is "/" or the last char of tBase is "\"
      delete the last char of tBase
   end repeat
   return tBase
end _sourceBase

-- ---------------------------------------------------------------------------
-- Private: lists
-- ---------------------------------------------------------------------------

-- Read a source's index.json. Returns the list as an array, or an error
-- message.
private function _readIndex pBase
   local tURL, tRaw, tIndex, tThrown
   if pBase is empty then return "The source has no URL or path"
   put pBase & "/index.json" into tURL
   if tURL begins with "file:" then
      put URL ("binfile:" & char 6 to -1 of tURL) into tRaw
   else
      unload URL tURL
      put URL tURL into tRaw
      if the result is not empty then put empty into tRaw
   end if
   if tRaw is empty then
      return "Could not read index.json from the source. Check the URL or path and try again."
   end if
   try
      put JsonImport(textDecode(tRaw, "UTF-8")) into tIndex
   catch tThrown
      put empty into tIndex
   end try
   if tIndex is not an array or tIndex["entries"] is not an array then
      return "The source's index.json is not a gallery list"
   end if
   if tIndex["schema"] is not kSchema then
      return "The source's list is in a format this version of hxtpm cannot read (schema" && tIndex["schema"] & ")"
   end if
   return tIndex
end _readIndex

-- A source's entries, keyed by id. Kept for kListLifetime seconds.
private function _sourceEntries pSource
   local tName, tIndex, tEntries, tID, i
   put pSource["name"] into tName
   if sLists[tName]["entries"] is an array and the seconds - sLists[tName]["time"] < kListLifetime then
      return sLists[tName]["entries"]
   end if
   put _readIndex(_sourceBase(pSource)) into tIndex
   if tIndex is not an array then return empty
   repeat with i = 1 to the number of elements of tIndex["entries"]
      put tIndex["entries"][i]["id"] into tID
      if _safeName(tID) then put tIndex["entries"][i] into tEntries[tID]
   end repeat
   put tEntries into sLists[tName]["entries"]
   put the seconds into sLists[tName]["time"]
   return tEntries
end _sourceEntries

-- Find a package in the named source, or in all of them in order. The entry
-- comes back with "source" set to the name of the source that lists it.
private function _findEntry pName, pSourceName
   local tSources, tEntries, tEntry, i
   if not _safeName(pName) then return empty
   put _loadSources() into tSources
   repeat with i = 1 to the number of elements of tSources
      if pSourceName is not empty and tSources[i]["name"] is not pSourceName then next repeat
      put _sourceEntries(tSources[i]) into tEntries
      if tEntries[pName] is an array then
         put tEntries[pName] into tEntry
         put tSources[i]["name"] into tEntry["source"]
         return tEntry
      end if
   end repeat
   return empty
end _findEntry

-- The version, files and minEngine of one release of an entry: the current
-- one when pVersion is empty, otherwise the current one or one from history.
private function _release pEntry, pVersion
   local tRelease, i
   if pVersion is empty or hxtpmCompareVersions(pVersion, pEntry["version"]) is 0 then
      put pEntry["version"] into tRelease["version"]
      put pEntry["files"] into tRelease["files"]
      put pEntry["minEngine"] into tRelease["minEngine"]
      return tRelease
   end if
   repeat with i = 1 to the number of elements of pEntry["history"]
      if hxtpmCompareVersions(pVersion, pEntry["history"][i]["version"]) is 0 then
         return pEntry["history"][i]
      end if
   end repeat
   return empty
end _release

-- ---------------------------------------------------------------------------
-- Private: install
-- ---------------------------------------------------------------------------

-- Check a request and start downloading. Everything that can be refused is
-- refused here, before anything is fetched.
private command _begin pName, pVersion, pSourceName, pOptional, pCaller, pMessage
   local tEntry, tRelease, tFile, tFiles, tError, i

   if hxtpmBusy() is not empty then
      _tell pCaller, pMessage, pName, hxtpmBusy() && "is still being installed. Try again when it has finished."
      exit _begin
   end if
   put empty into sJob

   put _findEntry(pName, pSourceName) into tEntry
   if tEntry is not an array then
      if pSourceName is empty then
         _tell pCaller, pMessage, pName, "No source lists " & pName
      else
         _tell pCaller, pMessage, pName, pSourceName && "does not list" && pName
      end if
      exit _begin
   end if

   put _release(tEntry, pVersion) into tRelease
   if tRelease is not an array then
      _tell pCaller, pMessage, pName, "Version" && pVersion && "of" && pName && "is not listed"
      exit _begin
   end if

   if tRelease["minEngine"] is not empty and hxtpmCompareVersions(the version, tRelease["minEngine"]) < 0 then
      _tell pCaller, pMessage, pName, tEntry["name"] && tRelease["version"] && "needs HyperXTalk" && \
            tRelease["minEngine"] && "or later. This is" && the version & "."
      exit _begin
   end if

   if tEntry["package"] is not empty and not _safeName(tEntry["package"]) then
      _tell pCaller, pMessage, pName, "Bad package name:" && tEntry["package"]
      exit _begin
   end if

   repeat with i = 1 to the number of elements of tRelease["files"]
      put tRelease["files"][i] into tFile
      if tFile["role"] is "install" or (pOptional and tFile["role"] is "optional") then
         put _checkFile(tFile, tEntry["source"]) into tError
         if tError is empty then
            put _how(tEntry, tFile) into tFile["how"]
            if tFile["how"] is empty then
               put tFile["name"] && "is a kind of file hxtpm cannot install (" & tFile["kind"] & ")" into tError
            end if
         end if
         if tError is not empty then
            _tell pCaller, pMessage, pName, tError
            exit _begin
         end if
         put tFile into tFiles[the number of elements of tFiles + 1]
      end if
   end repeat
   if tFiles is not an array then
      _tell pCaller, pMessage, pName, tEntry["name"] && "has no files to install"
      exit _begin
   end if

   put pName into sJob["name"]
   put tRelease["version"] into sJob["version"]
   put tEntry into sJob["entry"]
   put tFiles into sJob["files"]
   put pOptional into sJob["optional"]
   put pCaller into sJob["caller"]
   put pMessage into sJob["message"]
   put 0 into sJob["index"]
   put the seconds into sJob["touched"]
   _nextDownload
end _begin

-- Why a file cannot be used, or empty if it can.
private function _checkFile pFile, pSourceName
   local tURL
   if not _safeName(pFile["name"]) then
      return "Bad file name:" && pFile["name"]
   end if
   if the length of pFile["sha256"] is not 64 then
      return pFile["name"] && "has no checksum in the list, so it will not be used"
   end if
   put pFile["url"] into tURL
   if the number of lines of tURL is not 1 then return pFile["name"] && "has no usable address"
   if pSourceName is kOfficialName then
      if not (tURL begins with "https://github.com/" or tURL begins with "https://raw.githubusercontent.com/") then
         return pFile["name"] && "is not hosted on GitHub"
      end if
   else if not (tURL begins with "https://") then
      return pFile["name"] && "is not served over https"
   end if
   return empty
end _checkFile

-- How a file is installed: extension, folder, plugin or library. Empty if it
-- cannot be.
private function _how pEntry, pFile
   if pFile["kind"] is "extension" then return "extension"
   if pEntry["package"] is not empty and pFile["kind"] is among the items of "script,other" then return "folder"
   if pEntry["type"] is "plugin" and pFile["kind"] is among the items of "script,stack" then return "plugin"
   if pFile["kind"] is "script" then return "library"
   return empty
end _how

private command _nextDownload
   local tURL
   add 1 to sJob["index"]
   put the seconds into sJob["touched"]
   if sJob["index"] > the number of elements of sJob["files"] then
      _place
      exit _nextDownload
   end if
   put sJob["files"][sJob["index"]]["url"] into tURL
   unload URL tURL
   load URL tURL with message "hxtpmFileLoaded"
end _nextDownload

on hxtpmFileLoaded pURL, pStatus
   local tFile, tData
   if sJob is not an array then exit hxtpmFileLoaded
   put sJob["files"][sJob["index"]] into tFile
   if pURL is not tFile["url"] then exit hxtpmFileLoaded
   if pStatus is "cached" then put URL pURL into tData
   unload URL pURL
   if tData is empty then
      _finish tFile["name"] && "could not be downloaded (" & pStatus & ")"
      exit hxtpmFileLoaded
   end if
   if _sha256(tData) is not tFile["sha256"] then
      _finish tFile["name"] && "does not match its checksum in the list, so nothing was installed"
      exit hxtpmFileLoaded
   end if
   put tData into sJob["data"][sJob["index"]]
   _nextDownload
end hxtpmFileLoaded

-- Every file is downloaded and checked. Only now is the installed version
-- removed and the new one put in place.
private command _place
   local tRecords, tName, tError, tThrown, i
   put sJob["name"] into tName
   put _records() into tRecords
   if tRecords[tName] is an array then
      _removeItems tRecords[tName]["items"]
      put the result into tError
      delete variable tRecords[tName]
      _saveRecords tRecords
      if tError is not empty then
         _finish "The installed version could not be removed." && tError
         exit _place
      end if
   end if

   repeat with i = 1 to the number of elements of sJob["files"]
      put empty into tError
      try
         _placeFile sJob["files"][i], sJob["data"][i]
         put the result into tError
      catch tThrown
         put sJob["files"][i]["name"] & ":" && line 1 of tThrown into tError
      end try
      if tError is not empty then
         -- leave nothing half installed
         _removeItems sJob["items"]
         _finish tError
         exit _place
      end if
   end repeat

   put sJob["version"] into tRecords[tName]["version"]
   put sJob["entry"]["source"] into tRecords[tName]["source"]
   put _today() into tRecords[tName]["installed"]
   put (sJob["optional"] is true) into tRecords[tName]["optional"]
   put sJob["items"] into tRecords[tName]["items"]
   _saveRecords tRecords
   _finish empty
end _place

-- Put one checked file where it belongs and note it in the job, so it can be
-- removed again. Returns empty, or what went wrong.
private command _placeFile pFile, pData
   local tItem, tFolder, tPath, tManifest, tError
   put pFile["name"] into tItem["file"]
   put pFile["how"] into tItem["how"]

   switch pFile["how"]
      case "extension"
         -- the extension manager reads the package from the Extensions folder,
         -- and cannot read one from the system's temporary folder on macOS
         put revEnvironmentUserExtensionsPath() into tFolder
         _ensureFolder tFolder
         put tFolder & "/hxtpm-" & the milliseconds & ".lce" into tPath
         put pData into URL ("binfile:" & tPath)
         extensionValidateLCEPackage tPath, tManifest
         put the result into tError
         if tError is not empty then
            delete file tPath
            return pFile["name"] && "is not a usable extension:" && tError
         end if
         revIDEExtensionInstall tPath
         delete file tPath
         if there is no folder (tFolder & "/" & tManifest["name"] & "." & tManifest["version"]) then
            return "The extension manager did not install" && pFile["name"]
         end if
         -- the extension's own name, which need not be the package's
         put tManifest["name"] into tItem["name"]
         break

      case "folder"
         -- files that belong together: one folder, found by the IDE at start-up
         put revEnvironmentUserExtensionsPath() into tFolder
         _ensureFolder tFolder
         put tFolder & "/" & sJob["entry"]["package"] & "." & sJob["version"] into tFolder
         _ensureFolder tFolder
         put pData into URL ("binfile:" & tFolder & "/" & pFile["name"])
         if the result is not empty then return "Could not write" && pFile["name"] & ":" && the result
         put tFolder into tItem["path"]
         put true into sJob["restart"]
         break

      case "plugin"
         put revEnvironmentUserPluginsPath() into tFolder
         _ensureFolder tFolder
         put tFolder & "/" & pFile["name"] into tPath
         put pData into URL ("binfile:" & tPath)
         if the result is not empty then return "Could not write" && pFile["name"] & ":" && the result
         put tPath into tItem["path"]
         put tItem into sJob["items"][the number of elements of sJob["items"] + 1]
         revIDEUpdatePlugins
         return empty

      case "library"
         -- one folder per library, as the IDE's start-up loader expects
         put revEnvironmentUserLibraries() into tFolder
         _ensureFolder tFolder
         put tFolder & "/" & sJob["name"] into tFolder
         if sJob["libraries"] > 0 then put "-" & (sJob["libraries"] + 1) after tFolder
         add 1 to sJob["libraries"]
         _ensureFolder tFolder
         put tFolder & "/" & pFile["name"] into tPath
         put pData into URL ("binfile:" & tPath)
         if the result is not empty then return "Could not write" && pFile["name"] & ":" && the result
         put tFolder into tItem["path"]
         put tPath into tItem["script"]
         -- noted before loading, so a script that fails to load is still removed
         put tItem into sJob["items"][the number of elements of sJob["items"] + 1]
         start using stack tPath
         return empty

      default
         return pFile["name"] && "cannot be installed"
   end switch

   put tItem into sJob["items"][the number of elements of sJob["items"] + 1]
   return empty
end _placeFile

-- Undo what _placeFile did, last item first. Returns empty or an error.
private command _removeItems pItems
   local tItem, tError, tIgnored, i
   repeat with i = the number of elements of pItems down to 1
      put pItems[i] into tItem
      switch tItem["how"]
         case "extension"
            -- its result is not checked: the extension manager can report
            -- harmless errors from tidying its own windows
            revIDEExtensionUninstall tItem["name"]
            break
         case "library"
            try
               stop using stack tItem["script"]
               delete stack tItem["script"]
            catch tIgnored
            end try
            if there is a folder tItem["path"] then revDeleteFolder tItem["path"]
            if there is a folder tItem["path"] then put "Could not remove" && tItem["path"] into tError
            break
         case "folder"
            if there is a folder tItem["path"] then revDeleteFolder tItem["path"]
            if there is a folder tItem["path"] then put "Could not remove" && tItem["path"] into tError
            break
         case "plugin"
            if there is a file tItem["path"] then delete file tItem["path"]
            if there is a file tItem["path"] then put "Could not remove" && tItem["path"] into tError
            revIDEUpdatePlugins
            break
      end switch
   end repeat
   return tError
end _removeItems

-- End the job and tell whoever asked for it.
private command _finish pError
   local tJob
   put sJob into tJob
   put empty into sJob
   _tell tJob["caller"], tJob["message"], tJob["name"], pError, (pError is empty and tJob["restart"] is true)
end _finish

private function _jobIsDead
   return the seconds - sJob["touched"] > kJobTimeout
end _jobIsDead

-- Send a completion message, if the object that asked is still there.
private command _tell pCaller, pMessage, pName, pSecond, pThird
   if pCaller is empty or not exists(pCaller) then exit _tell
   dispatch pMessage to pCaller with pName, pSecond, pThird
end _tell

-- ---------------------------------------------------------------------------
-- Private: the record of what is installed
-- ---------------------------------------------------------------------------

private function _recordsFilePath
   return _dataFolder() & "/installed.json"
end _recordsFilePath

private function _records
   local tRaw, tRecords, tThrown
   if there is no file _recordsFilePath() then return empty
   put URL ("binfile:" & _recordsFilePath()) into tRaw
   if tRaw is empty then return empty
   try
      put JsonImport(textDecode(tRaw, "UTF-8")) into tRecords
   catch tThrown
      put empty into tRecords
   end try
   return tRecords
end _records

-- Written by hand, with every value as text: JsonExport would turn a version
-- such as 1.10 into the number 1.1.
private command _saveRecords pRecords
   local tOut, tName, tRecord, tItems, tItem, tKey, i
   _ensureFolder revEnvironmentUserLibraries()
   _ensureFolder _dataFolder()
   if pRecords is not an array or the number of elements of pRecords is 0 then
      if there is a file _recordsFilePath() then delete file _recordsFilePath()
      exit _saveRecords
   end if

   repeat for each key tName in pRecords
      put pRecords[tName] into tRecord
      put empty into tItems
      repeat with i = 1 to the number of elements of tRecord["items"]
         put empty into tItem
         repeat for each key tKey in tRecord["items"][i]
            put _json(tKey) & ":" & _json(tRecord["items"][i][tKey]) & comma after tItem
         end repeat
         delete the last char of tItem
         put "{" & tItem & "}," after tItems
      end repeat
      delete the last char of tItems
      put _json(tName) & ":{" & \
            _json("version") & ":" & _json(tRecord["version"]) & comma & \
            _json("source") & ":" & _json(tRecord["source"]) & comma & \
            _json("installed") & ":" & _json(tRecord["installed"]) & comma & \
            _json("optional") & ":" & (tRecord["optional"] is true) & comma & \
            _json("items") & ":[" & tItems & "]}," & return after tOut
   end repeat
   delete char -2 to -1 of tOut
   put textEncode("{" & return & tOut & return & "}" & return, "UTF-8") into URL ("binfile:" & _recordsFilePath())
end _saveRecords

-- ---------------------------------------------------------------------------
-- Private: utilities
-- ---------------------------------------------------------------------------

private function _json pText
   replace "\" with "\\" in pText
   replace quote with "\" & quote in pText
   replace return with "\n" in pText
   replace tab with "\t" in pText
   return quote & pText & quote
end _json

private function _sha256 pData
   local tHex
   get binaryDecode("H*", messageDigest(pData, "SHA-256"), tHex)
   return toLower(tHex)
end _sha256

-- True for a name that is safe to use as part of a path.
private function _safeName pName
   if pName is empty or the number of lines of pName > 1 then return false
   if pName contains "/" or pName contains "\" or pName begins with "." then return false
   return true
end _safeName

-- The number a version part starts with; what follows it goes into rRest.
private function _versionPart pPart, @rRest
   local tNumber
   put 0 into tNumber
   repeat while pPart is not empty and char 1 of pPart is in "0123456789"
      put tNumber * 10 + char 1 of pPart into tNumber
      delete char 1 of pPart
   end repeat
   put pPart into rRest
   return tNumber
end _versionPart

private function _today
   local tDate
   put the seconds into tDate
   convert tDate to dateItems
   return format("%04d-%02d-%02d", item 1 of tDate, item 2 of tDate, item 3 of tDate)
end _today

private command _ensureFolder pFolder
   if there is no folder pFolder then create folder pFolder
end _ensureFolder
