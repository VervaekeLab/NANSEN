classdef FileAdapterRegistryTest < matlab.unittest.TestCase
%FileAdapterRegistryTest Tests for nansen.plugin.fileadapter.Registry.
%
%   Each test writes its sources to a temporary folder, so no Project
%   object is needed. The tests cover discovery of sidecar-based adapters
%   and of a class-based adapter, filtering by file extension, precedence
%   between sources, the order of the list, the detection of changed
%   adapter files, and the char and cell fields that
%   nansen.dataio.listFileAdapters returns. listFileAdapters is given a
%   struct with a FileAdapterRegistry field in place of a project.
%
%   The deprecation tests use the core module.

    properties (Constant)
        % FileCheckWait - Seconds to wait before the registry lists the
        % adapter files again. The registry checks at most once per second,
        % and the modification time of a file has a resolution of one second.
        FileCheckWait = 1.1
    end

    properties
        TempDir (1,1) string
    end

    methods (TestMethodSetup)
        function createTempDir(testCase)
            testCase.TempDir = string(tempname());
            mkdir(testCase.TempDir)
            testCase.addTeardown(@() rmdir(testCase.TempDir, 's'))
        end
    end

    methods (Test)

        function testSourceWithNoFileadapterFolderIsEmpty(testCase)
            reg = nansen.plugin.fileadapter.Registry();
            emptyDir = fullfile(testCase.TempDir, 'empty_source');
            mkdir(emptyDir)

            reg.pinBottom("empty", emptyDir);
            reg.reconcile();

            testCase.verifyEmpty(reg.list())
        end

        function testRegistryIsProjectAgnostic(testCase)
            % The registry can be constructed and used without any Project.
            reg = nansen.plugin.fileadapter.Registry();
            dirA = testCase.makeSidecarSource('sourceA', 'TestSidecar', 'mat');
            reg.pinBottom("src-a", dirA);
            reg.reconcile();

            entries = reg.list();
            testCase.verifyNotEmpty(entries)
            testCase.verifyTrue(any([entries.FileAdapterName] == "TestSidecar"))
        end

        function testSidecarAdapterDiscovery(testCase)
            reg = nansen.plugin.fileadapter.Registry();
            srcDir = testCase.makeSidecarSource('src', 'MyAdapter', 'csv');
            reg.pinBottom("src", srcDir);
            reg.reconcile();

            entries = reg.list();
            testCase.verifyNumElements(entries, 1)
            testCase.verifyEqual(entries.FileAdapterName, "MyAdapter")
            testCase.verifyTrue(entries.IsDynamic)
        end

        function testFilterByFileExtension(testCase)
            reg = nansen.plugin.fileadapter.Registry();
            srcDir = fullfile(testCase.TempDir, 'multi');
            testCase.makeSidecarSourceInDir(srcDir, 'TxtAdapter', 'txt');
            testCase.makeSidecarSourceInDir(srcDir, 'CsvAdapter', 'csv');
            reg.pinBottom("src", srcDir);
            reg.reconcile();

            csvEntries = reg.list("csv");
            testCase.verifyNumElements(csvEntries, 1)
            testCase.verifyEqual(csvEntries.FileAdapterName, "CsvAdapter")
        end

        function testFilterByExtensionWithDot(testCase)
            reg = nansen.plugin.fileadapter.Registry();
            srcDir = testCase.makeSidecarSource('src', 'MatAdapter', 'mat');
            reg.pinBottom("src", srcDir);
            reg.reconcile();

            withDot    = reg.list(".mat");
            withoutDot = reg.list("mat");
            testCase.verifyEqual([withDot.FileAdapterName], [withoutDot.FileAdapterName])
        end

        function testSourceAddAndRemoveDynamic(testCase)
            reg = nansen.plugin.fileadapter.Registry();
            srcA = testCase.makeSidecarSource('A', 'AdapterA', 'h5');
            srcB = testCase.makeSidecarSource('B', 'AdapterB', 'npy');

            reg.addSource("src-a", srcA);
            reg.reconcile();
            testCase.verifyNumElements(reg.list(), 1)

            reg.addSource("src-b", srcB);
            reg.reconcile();
            testCase.verifyNumElements(reg.list(), 2)

            reg.removeSource("src-a");
            reg.reconcile();
            entries = reg.list();
            testCase.verifyNumElements(entries, 1)
            testCase.verifyEqual(entries.FileAdapterName, "AdapterB")
        end

        function testTopSourceWinsOnConflict(testCase)
            reg = nansen.plugin.fileadapter.Registry();
            srcBottom = testCase.makeSidecarSource('Bottom', 'SharedName', 'tif');
            srcTop    = testCase.makeSidecarSource('Top',    'SharedName', 'tiff');

            reg.pinBottom("bottom", srcBottom);
            reg.pinTop("top", srcTop);
            reg.reconcile();

            entries = reg.list();
            testCase.verifyNumElements(entries, 1)
            % Top source should win; its supported file type is '.tiff'
            testCase.verifyEqual(entries.SupportedFileTypes, ".tiff")
        end

        function testSidecarAdapterWithSeveralFileTypes(testCase)
        %testSidecarAdapterWithSeveralFileTypes One adapter in a source lists two file types
        %
        %   A source with one adapter gives a scalar adapter struct, and
        %   its SupportedFileTypes field holds two elements.
            srcDir = testCase.makeSidecarSource('src', 'TiffAdapter', ["tif", "tiff"]);
            reg = nansen.plugin.fileadapter.Registry();
            reg.pinBottom("src", srcDir);
            reg.reconcile();

            entries = reg.list();
            testCase.verifyNumElements(entries, 1)
            testCase.verifyEqual(entries.FileAdapterName, "TiffAdapter")
            testCase.verifyEqual(entries.SupportedFileTypes(:), [".tif"; ".tiff"])
        end

        function testClassAdapterOnPathAtFirstLookupIsFound(testCase)
        %testClassAdapterOnPathAtFirstLookupIsFound Sources are scanned at the first lookup
        %
        %   A project adds its sources to the registry before its folder is
        %   on the MATLAB path, and a class-based adapter is found only
        %   when it is on the path.
            import matlab.unittest.fixtures.PathFixture

            [codeFolder, sourceFolder] = testCase.makeClassAdapterSource('ClassAdapter', 'tsv');
            reg = nansen.plugin.fileadapter.Registry();
            reg.pinTop("project", sourceFolder);

            testCase.applyFixture(PathFixture(codeFolder));
            entries = reg.list();

            testCase.verifyEqual([entries.FileAdapterName], "ClassAdapter")
            testCase.verifyFalse(entries.IsDynamic)
        end

        function testListOrderFollowsRelativeFilePath(testCase)
        %testListOrderFollowsRelativeFilePath The list order does not follow the source order
        %
        %   Callers use the first adapter listed for a file extension as the
        %   default. Sidecar-based adapters are listed first, then classes
        %   in a class folder, then classes in a file, each by name. The
        %   two classes are in the source with the highest priority, and
        %   the class in a file has the first name of all.
            import matlab.unittest.fixtures.PathFixture

            [codeFolder, projectSource] = testCase.makeClassAdapterSource('AlphaFileClass', 'mat');
            testCase.makeClassAdapterSource('YankeeFolderClass', 'mat', InClassFolder=true);
            moduleSource = testCase.makeSidecarSource('module', 'ZuluSidecar', 'mat');
            coreSource = testCase.makeSidecarSource('core', 'MikeSidecar', 'mat');
            testCase.applyFixture(PathFixture(codeFolder));

            reg = nansen.plugin.fileadapter.Registry();
            reg.pinTop("project", projectSource);
            reg.addSource("module", moduleSource);
            reg.pinBottom("core", coreSource);

            entries = reg.list("mat");
            testCase.verifyEqual([entries.FileAdapterName], ...
                ["MikeSidecar", "ZuluSidecar", "YankeeFolderClass", "AlphaFileClass"])

            projectStub = struct('FileAdapterRegistry', reg);
            fileAdapterList = nansen.dataio.listFileAdapters("mat", Project=projectStub);
            testCase.verifyEqual(fileAdapterList(1).FileAdapterName, 'MikeSidecar')
        end

        function testNewAdapterFileIsFoundWithoutMarkStale(testCase)
        %testNewAdapterFileIsFoundWithoutMarkStale A file added after the scan is listed
        %
        %   One source has an adapter at the first scan and does not
        %   change. The other has no +fileadapter/ folder at the first scan.
            reg = nansen.plugin.fileadapter.Registry();
            sourceA = testCase.makeSidecarSource('A', 'AdapterA', 'txt');
            sourceB = fullfile(testCase.TempDir, 'B');
            mkdir(sourceB)
            reg.pinTop("src-a", sourceA);
            reg.pinBottom("src-b", sourceB);
            testCase.verifyEqual([reg.list().FileAdapterName], "AdapterA")

            testCase.makeSidecarSourceInDir(sourceB, 'AdapterB', 'tsv');
            pause(testCase.FileCheckWait)

            testCase.verifyNotEmpty(reg.get("AdapterB"))
            testCase.verifyEqual([reg.list().FileAdapterName], ["AdapterA", "AdapterB"])
        end

        function testModifiedOrDeletedAdapterFileIsScannedAgain(testCase)
        %testModifiedOrDeletedAdapterFileIsScannedAgain An edit and a deletion after the scan are seen
        %
        %   Two registries share the wait. The sidecar in the source of
        %   the first one is edited, the sidecar in the source of the
        %   second one is deleted.
            editedSource = testCase.makeSidecarSource('edited', 'EditedAdapter', 'txt');
            editedReg = nansen.plugin.fileadapter.Registry();
            editedReg.pinTop("src", editedSource);
            testCase.verifyNumElements(editedReg.list("txt"), 1)

            deletedSource = testCase.makeSidecarSource('deleted', 'DeletedAdapter', 'txt');
            deletedReg = nansen.plugin.fileadapter.Registry();
            deletedReg.pinTop("src", deletedSource);
            testCase.verifyNumElements(deletedReg.list(), 1)

            pause(testCase.FileCheckWait)
            testCase.makeSidecarSourceInDir(editedSource, 'EditedAdapter', 'csv');
            rmdir(fullfile(deletedSource, '+fileadapter', '+DeletedAdapter'), 's')

            testCase.verifyEmpty(editedReg.list("txt"))
            testCase.verifyNumElements(editedReg.list("csv"), 1)
            testCase.verifyEmpty(deletedReg.list())
        end

        function testUnchangedAdapterFilesAreNotScannedAgain(testCase)
        %testUnchangedAdapterFilesAreNotScannedAgain Listing the files again starts no scan
            reg = nansen.plugin.fileadapter.Registry();
            sourceA = testCase.makeSidecarSource('A', 'AdapterA', 'txt');
            sourceB = fullfile(testCase.TempDir, 'B');
            mkdir(sourceB)
            reg.pinTop("src-a", sourceA);
            reg.pinBottom("src-b", sourceB);

            reconciledCount = 0;
            addlistener(reg, 'PluginRegistryReconciled', @(~,~) incr());

            reg.list();
            pause(testCase.FileCheckWait)
            reg.list();
            testCase.verifyEqual(reconciledCount, 1)

            function incr()
                reconciledCount = reconciledCount + 1;
            end
        end

        function testListFileAdaptersReturnsCharAndCellFields(testCase)
        %testListFileAdaptersReturnsCharAndCellFields Text fields are char and file types a cell
        %
        %   Callers collect a field with braces and compare it with strcmp,
        %   which matches char elements only.
            srcDir = fullfile(testCase.TempDir, 'src');
            testCase.makeSidecarSourceInDir(srcDir, 'TiffAdapter', ["tif", "tiff"]);
            testCase.makeSidecarSourceInDir(srcDir, 'CsvAdapter', "csv");
            projectStub = testCase.makeProjectStub(srcDir);

            fileAdapterList = nansen.dataio.listFileAdapters(Project=projectStub);

            testCase.verifySize(fileAdapterList, [2, 1])
            testCase.verifyTrue(iscellstr({fileAdapterList.FileAdapterName}))
            testCase.verifyTrue(iscellstr({fileAdapterList.FunctionName}))
            testCase.verifyTrue(iscellstr({fileAdapterList.DataType}))
            testCase.verifyTrue(all(arrayfun(@(s) iscellstr(s.SupportedFileTypes), fileAdapterList)))
            testCase.verifyEqual(nnz(strcmp({fileAdapterList.FileAdapterName}, 'TiffAdapter')), 1)
        end

        function testListFileAdaptersReturnsPlaceholderWithoutMatch(testCase)
        %testListFileAdaptersReturnsPlaceholderWithoutMatch No match gives one 'N/A' element
            srcDir = testCase.makeSidecarSource('src', 'CsvAdapter', "csv");
            projectStub = testCase.makeProjectStub(srcDir);

            fileAdapterList = nansen.dataio.listFileAdapters("tif", Project=projectStub);

            testCase.verifyEqual(fileAdapterList.FileAdapterName, 'N/A')
            testCase.verifyEqual(fileAdapterList.SupportedFileTypes, {})
        end

        function testModuleDeprecationWarning(testCase)
            module = nansen.module.Module.fromName( ...
                nansen.common.constant.BaseModuleName);
            testCase.verifyWarning( ...
                @() module.FileAdapters, ...
                'NANSEN:DeprecatedPath:ModuleFileAdapters')
        end

        function testModuleDisplayDoesNotWarn(testCase)
        %testModuleDisplayDoesNotWarn Displaying a module does not read FileAdapters
        %
        %   The default display reads every visible property, and the get
        %   method of FileAdapters warns that the property is deprecated.
            module = nansen.module.Module.fromName( ...
                nansen.common.constant.BaseModuleName);
            testCase.verifyWarningFree(@() formattedDisplayText(module))
        end

        function testGetTableFileAdapterDeprecationWarning(testCase)
            module = nansen.module.Module.fromName( ...
                nansen.common.constant.BaseModuleName);
            testCase.verifyWarning( ...
                @() module.getTable('FileAdapter'), ...
                'NANSEN:DeprecatedPath:ModuleFileAdapters')
        end
    end

    methods (Access = private)
        function projectStub = makeProjectStub(~, sourceFolder)
        %makeProjectStub Stand-in for a project whose registry has one source
        %
        %   listFileAdapters reads only the FileAdapterRegistry property of
        %   the project it is given.
            registry = nansen.plugin.fileadapter.Registry();
            registry.pinTop("project", sourceFolder);
            projectStub = struct('FileAdapterRegistry', registry);
        end

        function [codeFolder, sourceFolder] = makeClassAdapterSource(testCase, adapterName, extension, options)
        %makeClassAdapterSource Write a class-based adapter to the class adapter source.
        %
        %   The source is a package folder in codeFolder, like the
        %   code/+projectname folder of a project. The package is named
        %   after the temporary folder, so that each test defines its own
        %   classes. The class file is written to the +fileadapter/ folder
        %   of the source, or to an @adapterName folder in it when
        %   InClassFolder is true.
            arguments
                testCase
                adapterName (1,1) string
                extension (1,1) string
                options.InClassFolder (1,1) logical = false
            end
            codeFolder = fullfile(testCase.TempDir, 'code');
            [~, packageName] = fileparts(testCase.TempDir);
            sourceFolder = fullfile(codeFolder, "+" + packageName);
            adapterFolder = fullfile(sourceFolder, '+fileadapter');
            if options.InClassFolder
                adapterFolder = fullfile(adapterFolder, "@" + adapterName);
            end
            mkdir(adapterFolder)

            classDefinition = sprintf([ ...
                'classdef %s < nansen.dataio.FileAdapter\n', ...
                '    properties (Constant)\n', ...
                '        DataType = ''table''\n', ...
                '    end\n', ...
                '    properties (Constant, Hidden, Access = protected)\n', ...
                '        SUPPORTED_FILE_TYPES = {''%s''}\n', ...
                '    end\n', ...
                '    methods (Access = protected)\n', ...
                '        function data = readData(obj, varargin)\n', ...
                '            data = readtable(obj.Filename, ''FileType'', ''text'');\n', ...
                '        end\n', ...
                '    end\n', ...
                'end\n'], adapterName, extension);
            utility.filewrite(char(fullfile(adapterFolder, adapterName + ".m")), classDefinition)
        end

        function srcDir = makeSidecarSource(testCase, name, adapterName, extensions)
        %makeSidecarSource Create a temp source dir with one sidecar adapter.
            srcDir = fullfile(testCase.TempDir, name);
            testCase.makeSidecarSourceInDir(srcDir, adapterName, extensions);
        end

        function makeSidecarSourceInDir(~, srcDir, adapterName, extensions)
        %makeSidecarSourceInDir Write a fileadapter.json sidecar into srcDir.
        %
        %   extensions holds one or more file types without a dot. The JSON
        %   has a "_type" field and lists each file type with a leading
        %   dot, matching the format the parser expects.
            faDir = fullfile(srcDir, '+fileadapter', ['+', adapterName]);
            if ~isfolder(faDir)
                mkdir(faDir)
            end

            fileTypeList = strjoin("""." + string(extensions) + """", ", ");

            % Build JSON manually so the field is literally "_type"
            % (jsonencode would produce "x_type" from a struct, which also
            % works after jsondecode, but this matches the canonical format).
            jsonStr = sprintf( ...
                ['{\n', ...
                '    "_type": "FileAdapter",\n', ...
                '    "_version": "1.0.0",\n', ...
                '    "Properties": {\n', ...
                '        "Name": "%s",\n', ...
                '        "Description": "",\n', ...
                '        "SupportedFileTypes": [%s],\n', ...
                '        "FileExpression": "",\n', ...
                '        "DataType": "generic",\n', ...
                '        "IsGeneral": false,\n', ...
                '        "ReadFunction": "",\n', ...
                '        "WriteFunction": "",\n', ...
                '        "ViewFunction": ""\n', ...
                '    }\n', ...
                '}'], adapterName, fileTypeList);

            utility.filewrite(fullfile(faDir, 'fileadapter.json'), jsonStr)
        end
    end
end
