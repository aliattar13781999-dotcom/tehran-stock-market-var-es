% Full-sample descriptive statistics and VaR/ES (not rolling backtests).
% Run with MATLAB and Statistics and Machine Learning Toolbox.
clc; clear; close all;
projectRoot = fileparts(fileparts(mfilename('fullpath')));
folderPath = fullfile(projectRoot, 'data');
resultsPath = fullfile(projectRoot, 'results');
if ~isfolder(resultsPath), mkdir(resultsPath); end
alphaLevels = [0.95 0.99];
minObs = 30;
outputName = 'Final_VaR_ES_Analysis.xlsx';
outputPath = fullfile(resultsPath, outputName);
if ~isfolder(folderPath), error('Input folder not found: %s', folderPath); end
for fn = ["jbtest","skewness","kurtosis","norminv","normpdf"]
    if isempty(which(char(fn))), error('Required MATLAB function not found: %s', char(fn)); end
end
files = dir(fullfile(folderPath, '*.xlsx'));
names = string({files.name});
skip = startsWith(names,'~$') | strcmpi(names,outputName) | strcmpi(names,'VaR_ES_Backtest_Results.xlsx');
files = files(~skip);
n = numel(files);
if n == 0, error('No input workbooks found.'); end

headers = {'StockName','TradingDays','MeanReturn','StdReturn','TailCount95', ...
    'VaR95_Normal','ES95_Normal','VaR95_Historical','ES95_Historical','TailCount99', ...
    'VaR99_Normal','ES99_Normal','VaR99_Historical','ES99_Historical','Status','Message'};
descHeaders = {'StockName','ValidReturns','MeanReturnPct','StdReturnPct', ...
    'Skewness','Kurtosis','JBStatistic','JBPValue','JBRejectAt5Pct'};
stock = strings(n,1); metrics = nan(n,13); desc = nan(n,7); reject = false(n,1);
ok = false(n,1); message = strings(n,1);
for i = 1:n
    [~,name] = fileparts(files(i).name); stock(i) = string(name);
    try
        pathIn = fullfile(folderPath, files(i).name);
        opts = detectImportOptions(pathIn,'VariableNamingRule','preserve');
        T = readtable(pathIn,opts);
        if isempty(T), error('Empty input table.'); end
        v = lower(string(T.Properties.VariableNames));
        v = erase(v,["_","<",">"," ","-",".",string(char(8204))]);
        col = [];
        for key = ["close","closingprice","lastprice","قیمتپایانی"]
            col = find(v == key,1);
            if ~isempty(col), break; end
        end
        if isempty(col), col = find(contains(v,'close'),1); end
        if isempty(col), error('Closing-price column not found.'); end
        x = T{:,col};
        if ~isnumeric(x), x = str2double(string(x)); end
        x = double(x(:));
        % Preserve row order. Never bridge a gap caused by an invalid price.
        x(~isfinite(x) | x<=0) = NaN;
        r = diff(log(x)); r = r(isfinite(r));
        m = numel(r);
        if m < minObs, error('Fewer than %d valid returns.',minObs); end
        mu = mean(r); s = std(r);
        if ~isfinite(mu) || ~isfinite(s) || s<=0, error('Invalid mean or standard deviation.'); end

        sk = skewness(r,0); ku = kurtosis(r,0); % Bias-corrected; normal kurtosis = 3
        [h,pJB,statJB] = jbtest(r,0.05);
        risk = nan(1,10);
        for j = 1:numel(alphaLevels)
            p = 1-alphaLevels(j); z = norminv(p); q = quantile(r,p);
            tail = r(r<=q);
            risk((j-1)*5+(1:5)) = [numel(tail), -(mu+s*z), ...
                -mu+s*normpdf(z)/p, -q, -mean(tail)];
        end
        if any(~isfinite([risk sk ku statJB pJB])), error('Nonfinite result.'); end
        metrics(i,:) = [m mu s risk];
        desc(i,:) = [m 100*mu 100*s sk ku statJB pJB];
        reject(i) = logical(h); ok(i) = true; message(i) = "پردازش با موفقیت انجام شد.";
    catch ME
        message(i) = string(ME.message);
        warning('Skipping %s: %s',files(i).name,ME.message);
    end
end
status = repmat("Error",n,1); status(ok) = "Success";
allResults = [table(stock,'VariableNames',headers(1)), ...
    array2table(metrics,'VariableNames',headers(2:14)), ...
    table(status,message,'VariableNames',headers(15:16))];
allResults = sortrows(allResults,'StockName');
descriptive = [table(stock(ok),'VariableNames',descHeaders(1)), ...
    array2table(desc(ok,:),'VariableNames',descHeaders(2:8)), ...
    table(reject(ok),'VariableNames',descHeaders(9))];
descriptive = sortrows(descriptive,'StockName');
% Finish writing a fresh workbook before replacing the previous output.
tmp = [tempname(resultsPath) '.xlsx'];
try
    writetable(allResults,tmp,'Sheet','AllResults');
    writetable(allResults(allResults.Status=="Success",:),tmp,'Sheet','SuccessfulResults');
    if any(~ok), writetable(allResults(allResults.Status=="Error",:),tmp,'Sheet','Errors'); end
    writetable(descriptive,tmp,'Sheet','DescriptiveStats');
    [moved,msg] = movefile(tmp,outputPath,'f');
    if ~moved, error('Cannot replace output workbook: %s',msg); end
catch ME
    if isfile(tmp), delete(tmp); end
    rethrow(ME);
end
fprintf('Inputs: %d | Successful: %d | Errors: %d\n',n,sum(ok),sum(~ok));
fprintf('JB rejected at 5%%: %d of %d successful series\n',sum(reject(ok)),sum(ok));
fprintf('Saved: %s\n',outputPath);
