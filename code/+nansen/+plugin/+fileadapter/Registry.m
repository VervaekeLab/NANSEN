classdef Registry < nansen.plugin.base.Registry
%Registry Project-owned registry for FileAdapter plugins.
%
%   Scans the +fileadapter/ subfolder of each registered source for
%   class-based adapters (classdef files) and sidecar-based adapters
%   (fileadapter.json files). A class-based adapter is found only when its
%   class is on the MATLAB path at the time of the scan.
%
%   list returns a struct array with one element per adapter.
%   nansen.dataio.listFileAdapters returns the same fields with the text
%   as char and the file types as a cell array.
%
%   Callers use the first adapter listed for a file extension as the
%   default adapter for that extension. list therefore returns the
%   adapters in an order that does not depend on their source: sorted by
%   the path of the adapter's file relative to the +fileadapter/ folder,
%   in character code order. For adapters directly in +fileadapter/ this
%   gives three groups, each sorted by name:
%       1. sidecar-based adapters   (+Name/fileadapter.json)
%       2. classes in a class folder (@Name/Name.m)
%       3. classes in a file         (Name.m)
%   The source order (see nansen.plugin.base.Registry) only decides which
%   adapter is kept when two sources have an adapter with the same name.
%
%   list and get look for changed adapter files at most once per second:
%   they list the files of each source again, and scan the sources when a
%   file was added, removed or modified since the last scan.
%
%   Fields per entry:
%       FileAdapterName     - Class name (string)
%       FunctionName        - Full MATLAB function/package name (string)
%       SupportedFileTypes  - Supported extensions (string array)
%       DataType            - Data type returned on load (string)
%       IsDynamic           - true for sidecar-based, false for class-based
%
%   See also: nansen.plugin.base.Registry, nansen.dataio.listFileAdapters

    properties (Constant, Access = private)
        % FileCheckInterval - Shortest time in seconds between two checks
        % of the sources for changed adapter files.
        FileCheckInterval = 1
    end

    properties (Access = private)
        % ScannedSources - Source folders of the last scan, each with the
        % adapter files that were found in it (as returned by dir).
        ScannedSources (1,:) struct = struct('path', {}, 'files', {})

        % RelativeFilePaths - For each adapter found in the last scan, the
        % path of its file relative to the +fileadapter/ folder of its
        % source. The keys are the FunctionName of the adapters.
        RelativeFilePaths (1,1) dictionary = dictionary(string.empty, string.empty)

        % LastFileCheckTime - Time (from tic) when the adapter files were
        % last listed, by a scan or by a check for changed files.
        LastFileCheckTime (1,1) uint64 = 0
    end

    methods % Public list extension
        function entries = list(obj, fileExtension)
        %list Return the struct array, optionally filtered by file extension.
        %
        %   entries = list() returns all adapters, sorted by the path of
        %     their file relative to the +fileadapter/ folder.
        %   entries = list(fileExtension) filters to adapters that support the
        %     given extension (with or without a leading dot).
            arguments
                obj
                fileExtension (1,1) string = ""
            end
            obj.markStaleIfFilesChanged()
            entries = list@nansen.plugin.base.Registry(obj);

            if isempty(entries)
                return
            end
            entries = obj.sortForListing(entries);

            if fileExtension == ""
                return
            end

            ext = strrep(fileExtension, ".", "");
            matchFcn = @(extList) any(contains(extList, ext, "IgnoreCase", true));
            keep = arrayfun(@(s) matchFcn(s.SupportedFileTypes), entries);
            entries = entries(keep);
        end

        function entry = get(obj, id)
        %get Return the adapter with the given name, or empty struct if not found.
            obj.markStaleIfFilesChanged()
            entry = get@nansen.plugin.base.Registry(obj, id);
        end

        function reconcile(obj)
        %reconcile Scan all sources and record the adapter files of each.
        %
        %   See also nansen.plugin.base.Registry/reconcile
            obj.ScannedSources = struct('path', {}, 'files', {});
            obj.RelativeFilePaths = dictionary(string.empty, string.empty);
            reconcile@nansen.plugin.base.Registry(obj)
        end
    end

    methods (Access = protected)
        function id = primaryId(~, entry)
        %primaryId Return the FileAdapterName as the unique entry id.
            id = string(entry.FileAdapterName);
        end

        function entries = scanSource(obj, sourceId, sourcePath) %#ok<INUSL>
        %scanSource Scan a +fileadapter/ subfolder for adapters.
        %
        %   Returns a struct array with the five standard adapter fields.
        %   Returns an empty struct with those fields if the source has no
        %   +fileadapter/ subfolder.
            emptyEntry = struct( ...
                'FileAdapterName', {}, ...
                'FunctionName',    {}, ...
                'SupportedFileTypes', {}, ...
                'DataType',   {}, ...
                'IsDynamic',  {});

            fileList = obj.listAdapterFiles(sourcePath);
            obj.ScannedSources(end+1) = struct('path', sourcePath, 'files', fileList);
            obj.LastFileCheckTime = tic();

            % The table is built for one file at a time, because it has no
            % row for a file that is not an adapter, and each adapter is
            % stored with the path of its own file.
            fileadapterRoot = fullfile(sourcePath, '+fileadapter');
            entries = emptyEntry;
            for i = 1:numel(fileList)
                tbl = nansen.dataio.FileAdapter.buildFileAdapterTable(fileList(i));
                if isempty(tbl)
                    continue
                end
                entry = obj.normalizeEntries(table2struct(tbl));
                filePath = string(fullfile(fileList(i).folder, fileList(i).name));
                obj.RelativeFilePaths(entry.FunctionName) = ...
                    erase(filePath, fileadapterRoot + filesep);
                entries(end+1) = entry; %#ok<AGROW>
            end
        end
    end

    methods (Access = private)
        function fileList = listAdapterFiles(~, sourcePath)
        %listAdapterFiles List the adapter files in the +fileadapter/ subfolder of a source.
        %
        %   fileList is a struct array as returned by dir. It is empty if
        %   the source has no +fileadapter/ subfolder.
            fileadapterRoot = fullfile(sourcePath, '+fileadapter');
            if ~isfolder(fileadapterRoot)
                fileList = [];
                return
            end

            mFiles    = nansen.module.Module.listMFiles( ...
                fileadapterRoot, ["read.m", "write.m", "view.m"]);
            jsonFiles = nansen.module.Module.listJsonFiles( ...
                fileadapterRoot, 'fileadapter');
            fileList  = [mFiles; jsonFiles];
        end

        function markStaleIfFilesChanged(obj)
        %markStaleIfFilesChanged Mark the registry stale if adapter files changed since the last scan.
        %
        %   Listing the files reads the folder tree of every source, so it
        %   is done at most once per FileCheckInterval.
            if obj.IsStale || toc(obj.LastFileCheckTime) <= obj.FileCheckInterval
                return
            end

            for i = 1:numel(obj.ScannedSources)
                scannedFiles = obj.ScannedSources(i).files;
                currentFiles = obj.listAdapterFiles(obj.ScannedSources(i).path);
                if nansen.module.Module.isFileListModified(scannedFiles, currentFiles)
                    obj.markStale()
                    break
                end
            end

            % The interval is counted from the end of the listing, so that
            % a listing that takes longer than the interval is not repeated
            % by every lookup.
            obj.LastFileCheckTime = tic();
        end

        function entries = sortForListing(obj, entries)
        %sortForListing Order entries by the path of their file relative to +fileadapter/.
            [~, pathOrder] = sort(obj.RelativeFilePaths([entries.FunctionName]));
            entries = entries(pathOrder);
        end

        function entries = normalizeEntries(~, entries)
        %normalizeEntries Keep file adapter metadata text fields as strings.
            for i = 1:numel(entries)
                entries(i).FileAdapterName = string(entries(i).FileAdapterName);
                entries(i).FunctionName = string(entries(i).FunctionName);
                entries(i).SupportedFileTypes = string(entries(i).SupportedFileTypes);
                entries(i).DataType = string(entries(i).DataType);
            end
        end
    end
end
