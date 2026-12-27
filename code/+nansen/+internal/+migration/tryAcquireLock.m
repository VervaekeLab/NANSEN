function releaseLock = tryAcquireLock(directory, options)
%tryAcquireLock Take the migration lock, unless the directory can not be written to
%
%   releaseLock = tryAcquireLock(directory) returns what
%   nansen.internal.migration.acquireLock returns, or [] when the lock file
%   could not be created. A directory that can not be written to needs no
%   lock, because nothing can migrate it, and the code that tries to will
%   report the failure in its own terms.
%
%   Name-value arguments:
%       TimeoutSeconds - How long to wait for another MATLAB. The default
%                        is that of nansen.internal.migration.acquireLock.
%
%   Throws NANSEN:Migration:LockTimeout when another MATLAB holds the lock
%   for longer than that.

    arguments
        directory (1,1) string
        options.TimeoutSeconds (1,1) double {mustBeNonnegative}
    end

    releaseLock = [];
    acquireLockArguments = namedargs2cell(options);

    try
        releaseLock = nansen.internal.migration.acquireLock(directory, acquireLockArguments{:});
    catch ME
        if strcmp(ME.identifier, 'NANSEN:Migration:LockTimeout')
            rethrow(ME)
        end
    end
end
