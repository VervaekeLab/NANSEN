classdef DeconvolutionMethodTest < matlab.unittest.TestCase
%DeconvolutionMethodTest The default deconvolution method resolves by name
%
%   nansen.module.twophoton.roisignals.deconvolveDff builds the function
%   it calls from the name of the deconvolution method and the package
%   nansen.module.twophoton.roisignals.process.deconvolve. The function
%   of the "caiman" method in that package forwards to the CaImAn
%   integration. These tests check that both names resolve; they do not
%   run a deconvolution, which needs the CaImAn toolbox.
%
%   Run tests:
%       runtests('twophotontest.DeconvolutionMethodTest')

    methods (Test)

        function testDefaultMethodResolvesInTheDeconvolvePackage(testCase)
            defaults = nansen.module.twophoton.roisignals.deconvolveDff();
            methodFunctionName = "nansen.module.twophoton.roisignals.process.deconvolve." ...
                + defaults.deconvolutionMethod;

            testCase.verifyEqual(string(defaults.deconvolutionMethod), "caiman")
            testCase.verifyNotEmpty(which(methodFunctionName), ...
                sprintf('"%s" is not on the path', methodFunctionName))
        end

        function testCaimanMethodHasAnIntegrationToForwardTo(testCase)
            testCase.verifyNotEmpty( ...
                which('nansen.module.twophoton.integration.caiman.deconvolve'))
        end
    end
end
