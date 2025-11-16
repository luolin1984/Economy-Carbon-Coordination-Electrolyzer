function Initialize_Electrolyzer()

global data model

% 1) 清空并初始化
yalmip('clear');
model = struct();
model.st = [];
model.objective = 0;
model.ops = sdpsettings('solver','mosek','verbose',1,'cachesolvers',1);

% ===== H2 默认参数（若用户没配）=====
if ~isfield(data,'h2'), data.h2 = struct(); end
d = data.h2;
set_if_empty = @(name,val) ~isfield(d,name) || isempty(d.(name));

if set_if_empty('P_elz_max'),      d.P_elz_max = 0.30; end      % p.u. 增加到0.30
if set_if_empty('eta_elz'),        d.eta_elz   = 0.020; end     % kg/kWh
if set_if_empty('alpha_q'),        d.alpha_q   = 0.20;  end     % 余热系数
if set_if_empty('bus_elz'),        d.bus_elz   = 12;    end
if set_if_empty('hnode_source'),   d.hnode_source = 1;  end

if set_if_empty('H2_Emax'),        d.H2_Emax   = 800;   end     % kg 增加到800
if set_if_empty('H2_Cmax'),        d.H2_Cmax   = 80;    end     % 增加到80
if set_if_empty('H2_Dmax'),        d.H2_Dmax   = 80;    end     % 增加到80
if set_if_empty('eta_c'),          d.eta_c     = 0.98;  end
if set_if_empty('eta_d'),          d.eta_d     = 0.98;  end
if set_if_empty('self_loss'),      d.self_loss = 0.001; end

if set_if_empty('use_h2_boiler'),  d.use_h2_boiler = true; end
if set_if_empty('eta_h2_boiler'),  d.eta_h2_boiler = 0.95; end
if set_if_empty('LHV_H2'),         d.LHV_H2    = 33.33; end
if set_if_empty('price_H2'),       d.price_H2  = 12;    end
if set_if_empty('c_water'),        d.c_water   = 0.003; end
if set_if_empty('K_ELZ'),          d.K_ELZ     = 0.02;  end

if set_if_empty('use_co2_cap'),    d.use_co2_cap = false; end
if set_if_empty('co2_cap'),        d.co2_cap     = inf;   end

data.h2 = d;
% 电网排放因子（若没配）
if ~isfield(data,'grid_ef') || isempty(data.grid_ef)
    data.grid_ef = 0.581;  % kg/kWh
end

%% 设参
data.r = data.mpc.branch(:,4)*10/(12.66^2);
data.x = data.mpc.branch(:,5)*10/(12.66^2);

data.upstream = zeros(data.E_net.num_node,data.E_net.num_branch);
data.dnstream = zeros(data.E_net.num_node,data.E_net.num_branch);
for i = 1:data.E_net.num_branch
    data.upstream(i+1,i) = 1;
end
for i=[1:17,19:21,23:24,26:32]
    data.dnstream(i,i) = 1;
end
data.dnstream(2,18) = 1;
data.dnstream(3,22) = 1;
data.dnstream(6,25) = 1;

data.Vmax = [ones(1,data.Horizon)
    1.1^2*ones(data.E_net.num_node-1,data.Horizon)];
data.Vmin = [ones(1,data.Horizon)
    0.9^2*ones(data.E_net.num_node-1,data.Horizon)];
data.Pgmax=[ones(1,data.Horizon);zeros(4,data.Horizon);ones(1,data.Horizon);...
    zeros(3,data.Horizon);ones(1,data.Horizon);zeros(7,data.Horizon);...
    ones(1,data.Horizon);zeros(5,data.Horizon);ones(1,data.Horizon);...
    zeros(6,data.Horizon)];
data.Qgmax = data.Pgmax;

data.Pijmax = 10*ones(data.E_net.num_branch,data.Horizon);
data.Qijmax = 10*ones(data.E_net.num_branch,data.Horizon);

data.num.Nunits_ESS = 1;
data.num.Nunits_HS  = 1;

% 清洗数据
data.mpc.device(~isfinite(data.mpc.device)) = 0;
data.heat.node_info(~isfinite(data.heat.node_info)) = 0;
data.heat.pipe_info(~isfinite(data.heat.pipe_info)) = 0;
data.heat.build_info(~isfinite(data.heat.build_info)) = 0;

end