function Pareto_eps(m)
% 扫描 m 个点的增广 ε-约束法（默认 8）
if nargin==0, m = 8; end
global data model

% 理想/端点（define_objective 已经求过端点）
G1_min = data.G1_x1;   % min cost 下的 cost
G2_at_G1min = data.G2_x1;

G2_min = data.G2_x2;   % min CO2 下的 CO2
G1_at_G2min = data.G1_x2;

% 生成 τ 序列（从 minCO2 到 maxCO2）
tau_min = G2_min * 0.95;    % 比最小碳排更低5%
tau_max = G2_at_G1min * 1.05; % 比最小成本对应的碳排更高5%
taus = linspace(tau_min, tau_max, m);

% 数值容差与惩罚（AUGMECON）
rng2 = max(1, abs(tau_max - tau_min));
eps_feas = 1e-6*rng2 + 1e-9;
rho = 1e-6;  % 惩罚系数，确保 s>0 时会被压下去

Pareto = nan(m,2);
SOLSTAT = cell(m,1);

for j = 1:m
    tau = taus(j);

    % 每次构造一套"当前约束"
    s = sdpvar(1,1);  % ε-松弛
    st_eps = [ model.st, ...
               model.obj2 <= tau + s, ...
               s >= 0 ];

    % 目标：min cost + rho*s
    obj_eps = model.obj1 + rho*s;

    sol = optimize(st_eps, obj_eps, model.ops);

    if sol.problem == 0
        Pareto(j,1) = value(model.obj1);
        Pareto(j,2) = value(model.obj2);
        SOLSTAT{j}  = 'OK';
        fprintf('[EPS] j=%2d  tau=%.3f  cost=%.0f  CO2=%.0f\n', ...
                 j, tau, Pareto(j,1), Pareto(j,2));
    else
        SOLSTAT{j} = sprintf('NG(%d)',sol.problem);
        fprintf('[EPS] j=%2d  tau=%.3f  infeasible/failed: %s\n', ...
                j, tau, yalmiperror(sol.problem));
    end
end

% 去掉无效行并去重（防止个别点重复）
Pareto = Pareto(all(isfinite(Pareto),2),:);
if ~isempty(Pareto)
    Pareto = unique(round(Pareto,6),'rows','stable');
end

% 存回 model
model.Pareto = Pareto;
model.Pareto_method = 'AUGMECON-ε';
model.Pareto_info.taus = taus(:);
model.Pareto_info.SOLSTAT = SOLSTAT;

% 也给出归一化坐标（可选）
L1 = data.G1_x2 - data.G1_x1;  if L1==0, L1 = 1; end
L2 = data.G2_x1 - data.G2_x2;  if L2==0, L2 = 1; end
G1_jun = (Pareto(:,1) - data.G1_x1)/L1;
G2_jun = (Pareto(:,2) - data.G2_x2)/L2;
model.Pareto_norm = [G1_jun, G2_jun];
end