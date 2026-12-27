classdef TryAcquireLockTest < matlab.unittest.TestCase
%TryAcquireLockTest Tests for taking the migration lock where a directory allows it
%
%   Run tests:
%       runtests('nansen.unittest.migration.TryAcquireLockTest')

    properties (Constant)
        LOCK_FILENAME = ".nansen_migration.lock"
    end

    properties
        Directory (1,1) string
        LockPath (1,1) string
    end

    methods (TestMethodSetup)
        function createDirectory(testCase)
            import matlab.unittest.fixtures.TemporaryFolderFixture

            fixture = testCase.applyFixture(TemporaryFolderFixture);
            testCase.Directory = fullfile(fixture.Folder, "project");
            testCase.LockPath = fullfile(testCase.Directory, testCase.LOCK_FILENAME);
            mkdir(testCase.Directory)
        end
    end

    methods (Test)

        function testLockIsHeldUntilItIsReleased(testCase)
            releaseLock = nansen.internal.migration.tryAcquireLock(testCase.Directory);

            testCase.verifyNotEmpty(releaseLock)
            testCase.verifyTrue(isfile(testCase.LockPath))

            clear releaseLock

            testCase.verifyFalse(isfile(testCase.LockPath))
        end

        function testTimeoutIsNotSwallowed(testCase)
        % A lock that another MATLAB holds must stop the caller

            fclose(fopen(testCase.LockPath, 'w'));

            testCase.verifyError( ...
                @() nansen.internal.migration.tryAcquireLock(testCase.Directory, TimeoutSeconds=0), ...
                'NANSEN:Migration:LockTimeout')
        end

        function testDirectoryThatCanNotBeWrittenToGivesNoLock(testCase)
            testCase.makeDirectoryReadOnly()

            releaseLock = nansen.internal.migration.tryAcquireLock(testCase.Directory);

            testCase.verifyEmpty(releaseLock)
            testCase.verifyFalse(isfile(testCase.LockPath))
        end
    end

    methods (Access = private)

        function makeDirectoryReadOnly(testCase)
        %makeDirectoryReadOnly Remove write permission from the directory for this test
        %
        %   Write protection of a folder does not keep files from being
        %   created in it on Windows, nor for a superuser, in which case
        %   the failure the test needs can not be produced.

            testCase.assumeFalse(ispc, 'A read only folder accepts new files on Windows.')

            fileattrib(testCase.Directory, '-w');
            testCase.addTeardown(@() fileattrib(testCase.Directory, '+w'))

            probePath = fullfile(testCase.Directory, "probe");
            fileId = fopen(probePath, 'w');
            if fileId ~= -1
                fclose(fileId);
                delete(probePath)
                testCase.assumeFail('Write protection has no effect for this user.')
            end
        end
    end
end
