function Main_VaR_ES_Backtest()
% Full-period rolling VaR/ES backtests. Input rows must be oldest first.
clc; close all;
projectRoot = fileparts(fileparts(mfilename('fullpath')));
folderPath = fullfile(projectRoot,'data');
resultsPath = fullfile(projectRoot,'results');
if ~isfolder(resultsPath), mkdir(resultsPath); end
windowSize = 250; alphas = [0.95 0.99]; significanceLevel = 0.05;
outputFile = fullfile(resultsPath,'VaR_ES_Backtest_Results.xlsx');
if ~isfolder(folderPath), error('Input folder not found: %s',folderPath); end
files = dir(fullfile(folderPath,'*.xlsx'));
names = string({files.name});
files = files(~startsWith(names,'~$') & ~strcmpi(names,'VaR_ES_Backtest_Results.xlsx'));
if isempty(files), error('No input workbooks found.'); end
fprintf('Input files: %d\n',numel(files));
metricNames = {'Exceptions','ExceptionRate','ExpectedExceptionRate','n00','n01','n10','n11', ...
    'piHat','pi01','pi11','Kupiec_LRuc','Kupiec_pValue','Kupiec_Result', ...
    'Christoffersen_LRind','Christoffersen_pValue','Christoffersen_Result', ...
    'ConditionalCoverage_LRcc','ConditionalCoverage_pValue','ConditionalCoverage_Result', ...
    'ES_tStatistic','ES_pValue','ES_Result'};
headers = [{'Stock','PriceColumn','Alpha','TestDays'},strcat('Normal_',metricNames),strcat('Historical_',metricNames)];
results = cell(numel(files)*numel(alphas),numel(headers)); row = 1;
for i = 1:numel(files)
    fileName = files(i).name; [~,stockName] = fileparts(fileName);
    try
        T = readtable(fullfile(folderPath,fileName));
        if isempty(T) || height(T)<windowSize+2, error('Insufficient price rows.'); end
        [closePrice,priceColumnName] = getPriceColumn(T);
    catch ME
        warning('Skipping %s: %s',fileName,ME.message); continue;
    end
    fprintf('%s: price column = %s\n',fileName,priceColumnName);
    closePrice = closePrice(:); validPrice = isfinite(closePrice) & closePrice>0;
    logPrice = nan(size(closePrice)); logPrice(validPrice) = log(closePrice(validPrice));
    ret = diff(logPrice);
    validPair = validPrice(1:end-1) & validPrice(2:end) & isfinite(ret);
    ret(~validPair) = NaN;
    for a = 1:numel(alphas)
        alpha = alphas(a); outSize = numel(ret)-windowSize;
        actualRet = nan(outSize,1); VaR_Normal = actualRet; ES_Normal = actualRet;
        VaR_Hist = actualRet; ES_Hist = actualRet;
        for t = 1:outSize
            w = ret(t:t+windowSize-1); currentActual = ret(t+windowSize);
            if any(~isfinite(w)) || ~isfinite(currentActual), continue; end
            actualRet(t) = currentActual;
            mu = mean(w); sigma = std(w,0);
            if isfinite(sigma) && sigma>0
                z = sqrt(2)*erfinv(2*(1-alpha)-1); phi = (1/sqrt(2*pi))*exp(-0.5*z^2);
                VaR_Normal(t) = -(mu+sigma*z); ES_Normal(t) = -(mu-sigma*(phi/(1-alpha)));
            end
            q = empiricalQuantile(w,1-alpha);
            if isfinite(q)
                VaR_Hist(t) = -q; tail = w(w<=q);
                if ~isempty(tail), ES_Hist(t) = -mean(tail); end
            end
        end
        normalOut = runBacktest(actualRet,VaR_Normal,ES_Normal,alpha,significanceLevel);
        historicalOut = runBacktest(actualRet,VaR_Hist,ES_Hist,alpha,significanceLevel);
        testDays = sum(isfinite(actualRet));
        if testDays>10
            results(row,:) = [{stockName,priceColumnName,alpha,testDays},normalOut,historicalOut]; row = row+1;
        else
            warning('Insufficient valid backtest days: %s',stockName);
        end
    end
end
if row==1, error('No valid results to save.'); end
ResultsTable = cell2table(results(1:row-1,:),'VariableNames',headers);
writetable(ResultsTable,outputFile);
fprintf('Rows: %d | Columns: %d\nSaved: %s\n',height(ResultsTable),width(ResultsTable),outputFile);
end

function [closePrice,selectedColumnName] = getPriceColumn(T)
names = T.Properties.VariableNames;
preferredNames = {'close','closeprice','adjclose','adjustedclose','closingprice','قیمت پایانی','قیمت آخرین','آخرین قیمت','قیمت'};
selectedColumn = [];
for j = 1:numel(names)
    if any(strcmpi(names{j},preferredNames)), selectedColumn = j; break; end
end
if isempty(selectedColumn)
    for j = 1:numel(names)
        currentName = lower(names{j});
        if contains(currentName,'close') || contains(currentName,'قیمت') || contains(currentName,'پایانی')
            selectedColumn = j; break;
        end
    end
end
if isempty(selectedColumn)
    for j = 1:width(T)
        if isnumeric(T{:,j}), selectedColumn = j; break; end
    end
end
if isempty(selectedColumn), error('Price column not found.'); end
selectedColumnName = names{selectedColumn}; closePrice = convertToNumeric(T{:,selectedColumn});
if isempty(closePrice), error('Empty price column.'); end
end

function x = convertToNumeric(rawData)
if isnumeric(rawData)
    x = double(rawData);
elseif iscell(rawData)
    x = nan(numel(rawData),1);
    for k = 1:numel(rawData)
        value = rawData{k};
        if isnumeric(value) && isscalar(value), x(k) = double(value);
        elseif ischar(value), x(k) = str2double(value); end
    end
elseif ischar(rawData) || iscategorical(rawData)
    x = str2double(cellstr(rawData));
else
    x = str2double(string(rawData));
end
end

function q = empiricalQuantile(x,p)
x = sort(x(:)); n = numel(x);
if n==0 || p<0 || p>1, q = NaN; return; end
position = 1+(n-1)*p; lo = floor(position); hi = ceil(position);
if lo==hi, q = x(lo); else, weight = position-lo; q = x(lo)*(1-weight)+x(hi)*weight; end
end

function out = runBacktest(actualRet,VaR,ES,alpha,significanceLevel)
actualRet = actualRet(:); VaR = VaR(:); ES = ES(:);
if numel(actualRet)~=numel(VaR) || numel(actualRet)~=numel(ES), error('Input lengths differ.'); end
p = 1-alpha; valid = isfinite(actualRet) & isfinite(VaR); N = sum(valid);
% Default: unavailable tests are not zero and are not non-rejections.
out = {NaN,NaN,p,0,0,0,0,NaN,NaN,NaN,NaN,NaN,'NotComputable',NaN,NaN,'NotComputable',NaN,NaN,'NotComputable',NaN,NaN,'NotComputable'};
if N==0, return; end
hit = false(size(actualRet)); hit(valid) = actualRet(valid)<-VaR(valid);
x = sum(hit(valid)); piHat = x/N; out([1 2 8]) = {x,piHat,piHat};
if x==0
    LRuc = -2*N*log(1-p);
elseif x==N
    LRuc = -2*N*log(p);
else
    logL0 = countLogProb(x,p)+countLogProb(N-x,1-p);
    logL1 = countLogProb(x,piHat)+countLogProb(N-x,1-piHat);
    LRuc = -2*(logL0-logL1);
end
LRuc = cleanLR(LRuc);
if isfinite(LRuc)
    pUC = gammainc(LRuc/2,0.5,'upper'); out(11:13) = {LRuc,pUC,decision(pUC,significanceLevel)};
end
% Only count transitions between adjacent valid forecast days.
pairs = valid(1:end-1) & valid(2:end); prev = hit(1:end-1); next = hit(2:end);
n00 = sum(pairs & ~prev & ~next); n01 = sum(pairs & ~prev & next);
n10 = sum(pairs & prev & ~next); n11 = sum(pairs & prev & next);
out(4:7) = {n00,n01,n10,n11}; row0 = n00+n01; row1 = n10+n11;
if row0>0, pi01 = n01/row0; out{9} = pi01; end
if row1>0, pi11 = n11/row1; out{10} = pi11; end
if row0>0 && row1>0
    pooledPi = (n01+n11)/(row0+row1);
    logL0 = countLogProb(n01,pooledPi)+countLogProb(n00,1-pooledPi)+countLogProb(n11,pooledPi)+countLogProb(n10,1-pooledPi);
    logL1 = countLogProb(n01,pi01)+countLogProb(n00,1-pi01)+countLogProb(n11,pi11)+countLogProb(n10,1-pi11);
    LRind = cleanLR(-2*(logL0-logL1));
    if isfinite(LRind)
        pInd = gammainc(LRind/2,0.5,'upper'); out(14:16) = {LRind,pInd,decision(pInd,significanceLevel)};
        LRcc = cleanLR(LRuc+LRind);
        if isfinite(LRcc)
            pCC = gammainc(LRcc/2,1,'upper'); out(17:19) = {LRcc,pCC,decision(pCC,significanceLevel)};
        end
    end
end
validES = hit & isfinite(ES); differences = -actualRet(validES)-ES(validES); nES = numel(differences);
if nES>=10
    sdDiff = std(differences,0);
    if isfinite(sdDiff) && sdDiff>0
        ESTStat = mean(differences)/(sdDiff/sqrt(nES));
        logESP = logStudentTPValue(ESTStat,nES-1);
        out(20:22) = {ESTStat,formatSmallPValue(logESP),decision(logESP,log(significanceLevel))};
    end
end
end

function result = decision(value,threshold)
if value>=threshold, result = 'NotRejected'; else, result = 'Rejected'; end
end

function logP = logStudentTPValue(tStat,df)
if ~isfinite(tStat) || df<=0, logP = NaN; return; end
if tStat==0, logP = 0; return; end
x = df/(df+tStat^2); logP = min(logRegularizedBetaLower(x,df/2,0.5),0);
end

function logValue = logRegularizedBetaLower(x,a,b)
if x<=0, logValue = -Inf; return; end
if x>=1, logValue = 0; return; end
if x>=0.5
    value = betainc(x,a,b);
    if value>0 && isfinite(value), logValue = log(value); return; end
end
seriesSum = 1; term = 1;
for n = 1:10000
    term = term*((a+n-1)*(1-b+n-1)/((a+n)*n))*x;
    seriesSum = seriesSum+term;
    if abs(term)<=eps*abs(seriesSum), break; end
end
if seriesSum<=0 || ~isfinite(seriesSum), logValue = -Inf; return; end
logValue = a*log(x)-log(a)-betaln(a,b)+log(seriesSum);
end

function pValue = formatSmallPValue(logP)
if isnan(logP), pValue = NaN; return; end
if logP==-Inf, pValue = '0 (underflow)'; return; end
log10P = logP/log(10);
if log10P>=-300, pValue = exp(logP); else
    exponent = floor(log10P); mantissa = 10^(log10P-exponent);
    pValue = sprintf('%.8fe%d',mantissa,exponent);
end
end

function value = countLogProb(count,probability)
if count==0, value = 0; elseif probability<=0 || probability>1, value = -Inf;
else, value = count*log(probability); end
end

function value = cleanLR(value)
if ~isfinite(value), value = NaN;
elseif value<0 && abs(value)<1e-10, value = 0;
elseif value<0, value = NaN; end
end
