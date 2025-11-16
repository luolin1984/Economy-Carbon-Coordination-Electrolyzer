function [data, report] = SanitizeData(data)
% 全局清洗：把 data 里 numeric 字段的 NaN/Inf 替换为安全值
% - 通用：NaN/Inf -> 0
% - 用作分母的常见列（热网 q、D、L 等） -> 极小正数 eps_pos
eps_pos = 1e-9;
logmsg = strings(0);

% mpc.device：直接 0 替换
if isfield(data,'mpc') && isfield(data.mpc,'device') && isnumeric(data.mpc.device)
    M = data.mpc.device; bad = ~isfinite(M);
    if any(bad(:))
        [r,c] = find(bad,1);
        logmsg(end+1) = sprintf("Fix mpc.device NaN/Inf @(%d,%d)->0", r,c);
        M(bad) = 0;
    end
    data.mpc.device = M;
end

% 热网 node_info：0 替换（上下限后续用约束兜住）
if isfield(data,'heat') && isfield(data.heat,'node_info') && isnumeric(data.heat.node_info)
    M = data.heat.node_info; bad = ~isfinite(M);
    if any(bad(:))
        [r,c] = find(bad,1);
        logmsg(end+1) = sprintf("Fix heat.node_info NaN/Inf @(%d,%d)->0", r,c);
        M(bad) = 0;
    end
    data.heat.node_info = M;
end

% 热网 pipe_info：定向修；q/D/L 做分母保护
if isfield(data,'heat') && isfield(data.heat,'pipe_info') && isnumeric(data.heat.pipe_info)
    M = data.heat.pipe_info; bad = ~isfinite(M);
    if any(bad(:))
        [r,c] = find(bad,1);
        logmsg(end+1) = sprintf("Fix heat.pipe_info NaN/Inf @(%d,%d)", r,c);
        M(bad) = 0;
    end
    if size(M,2) >= 9      % q_pipe
        q = M(:,9); q(~isfinite(q) | q<=0) = eps_pos; M(:,9)=q;
    end
    if size(M,2) >= 4      % D
        D = M(:,4); D(~isfinite(D) | D<=0) = eps_pos; M(:,4)=D;
    end
    if size(M,2) >= 3      % L
        L = M(:,3); L(~isfinite(L) | L<=0) = eps_pos; M(:,3)=L;
    end
    data.heat.pipe_info = M;
end

% 递归把剩余 numeric 字段里 NaN/Inf -> 0
data = recur_clean(data);

if isempty(logmsg)
    report = "[SanitizeData] No NaN/Inf found.";
else
    report = strjoin(["[SanitizeData] Fixes:", logmsg], newline);
end

function S = recur_clean(S)
    fn = fieldnames(S);
    for k=1:numel(fn)
        f = fn{k}; v = S.(f);
        if isnumeric(v)
            bad = ~isfinite(v);
            if any(bad(:)), v(bad) = 0; end
            S.(f) = v;
        elseif isstruct(v)
            S.(f) = recur_clean(v);
        end
    end
end
end