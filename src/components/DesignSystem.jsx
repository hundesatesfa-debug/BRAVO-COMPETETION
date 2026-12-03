import { useId } from 'react';
import { Link, NavLink } from 'react-router-dom';
import { ArrowUpRight } from 'lucide-react';

export function SectionHeading({ eyebrow, title, description, action }) {
  return <div className="ds-heading">
    <div>
      {eyebrow && <div className="eyebrow">{eyebrow}</div>}
      <h1>{title}</h1>
      {description && <p>{description}</p>}
    </div>
    {action}
  </div>;
}

export function KpiCard({ icon: Icon, label, value, hint, tone = '', trend, to }) {
  const body = <>
    <div className="ds-kpi-top">
      <span className={`ds-kpi-icon ${tone}`}>{Icon && <Icon size={17} />}</span>
      {trend && <span className="ds-kpi-trend">{trend}</span>}
    </div>
    <span className="ds-kpi-label">{label}</span>
    <strong className="ds-kpi-value">{value}</strong>
    {hint && <span className="ds-kpi-hint">{hint}</span>}
    {to && <span className="ds-kpi-hint">Open <ArrowUpRight size={12} /></span>}
  </>;

  return to ? <Link className="ds-kpi" to={to}>{body}</Link> : <article className="ds-kpi">{body}</article>;
}

export function ManagementTile({ icon: Icon, title, description, to }) {
  return <Link className="ds-tile" to={to}>
    {Icon && <Icon size={19} />}
    <span><strong>{title}</strong><small>{description}</small></span>
  </Link>;
}

export function TrendChart({ title, subtitle, value, change = '+12.4%', labels = [], series = [], color = '#2563eb' }) {
  const gradientId = `ds-trend-${useId().replace(/:/g, '')}`;
  const width = 640;
  const height = 180;
  const pad = 14;
  const max = Math.max(...series, 1) * 1.15;
  const points = series.length > 1
    ? series.map((item, index) => [
      pad + (index * (width - pad * 2)) / (series.length - 1),
      height - pad - (item / max) * (height - pad * 2),
    ])
    : [[pad, height - pad]];
  const line = points.map(([x, y], index) => `${index === 0 ? 'M' : 'L'} ${x.toFixed(1)} ${y.toFixed(1)}`).join(' ');
  const area = `${line} L ${points[points.length - 1][0].toFixed(1)} ${height - pad} L ${points[0][0].toFixed(1)} ${height - pad} Z`;

  return <article className="ds-card">
    <div className="ds-card-header">
      <div>
        <h3 className="ds-card-title">{title}</h3>
        {subtitle && <p className="ds-card-subtitle">{subtitle}</p>}
      </div>
      <div style={{ textAlign: 'right' }}>
        <div className="ds-chart-value">{value}</div>
        <span className="ds-legend"><span className="ds-legend-dot" style={{ background: color }} />{change}</span>
      </div>
    </div>
    <svg className="ds-chart" viewBox={`0 0 ${width} ${height}`} role="img" aria-label={`${title} trend chart`}>
      <defs>
        <linearGradient id={gradientId} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={color} stopOpacity="0.28" />
          <stop offset="100%" stopColor={color} stopOpacity="0" />
        </linearGradient>
      </defs>
      {[0, 1, 2, 3].map((row) => {
        const y = pad + (row * (height - pad * 2)) / 3;
        return <line key={row} x1={pad} y1={y} x2={width - pad} y2={y} stroke="#e2e8f0" strokeWidth="1" />;
      })}
      <path d={area} fill={`url(#${gradientId})`} />
      <path d={line} fill="none" stroke={color} strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" />
      {points.map(([x, y], index) => <circle key={index} cx={x} cy={y} r={index === points.length - 1 ? 5 : 3} fill="#ffffff" stroke={color} strokeWidth="2" />)}
      {labels.map((label, index) => {
        const x = pad + (index * (width - pad * 2)) / Math.max(labels.length - 1, 1);
        return <text key={`${label}-${index}`} x={x} y={height - 2} textAnchor="middle" fill="#94a3b8" fontSize="10">{label}</text>;
      })}
    </svg>
  </article>;
}

export function BarChart({ title, subtitle, labels = [], series = [] }) {
  const width = 640;
  const height = 200;
  const pad = 18;
  const max = Math.max(...series, 1) * 1.12;
  const slot = (width - pad * 2) / Math.max(series.length, 1);
  const barWidth = Math.min(slot * 0.52, 44);

  return <article className="ds-card">
    <div className="ds-card-header">
      <div>
        <h3 className="ds-card-title">{title}</h3>
        {subtitle && <p className="ds-card-subtitle">{subtitle}</p>}
      </div>
      <span className="ds-legend"><span className="ds-legend-dot" />Revenue</span>
    </div>
    <svg className="ds-chart" viewBox={`0 0 ${width} ${height}`} role="img" aria-label={`${title} bar chart`}>
      {[0, 1, 2, 3].map((row) => {
        const y = pad + (row * (height - pad * 2 - 14)) / 3;
        return <line key={row} x1={pad} y1={y} x2={width - pad} y2={y} stroke="#e2e8f0" strokeWidth="1" />;
      })}
      {series.map((item, index) => {
        const barHeight = (item / max) * (height - pad * 2 - 14);
        const x = pad + slot * index + (slot - barWidth) / 2;
        return <g key={index}>
          <rect x={x} y={height - pad - 14 - barHeight} width={barWidth} height={barHeight} rx="5" fill={index === series.length - 1 ? '#0f2952' : '#2563eb'} opacity={index === series.length - 1 ? 1 : 0.85} />
          <text x={x + barWidth / 2} y={height - 3} textAnchor="middle" fill="#94a3b8" fontSize="10">{labels[index] || ''}</text>
        </g>;
      })}
    </svg>
  </article>;
}

export function RadialGauge({ label, value, caption, color = '#2563eb', max = 100 }) {
  const radius = 52;
  const circumference = 2 * Math.PI * radius;
  const ratio = Math.max(0, Math.min(1, Number(value || 0) / max));

  return <article className="ds-gauge-card">
    <div className="ds-gauge">
      <svg viewBox="0 0 132 132" role="img" aria-label={`${label}: ${value}`}>
        <circle className="ds-gauge-track" cx="66" cy="66" r={radius} fill="none" strokeWidth="12" />
        <circle
          className="ds-gauge-value"
          cx="66"
          cy="66"
          r={radius}
          fill="none"
          stroke={color}
          strokeWidth="12"
          strokeDasharray={circumference}
          strokeDashoffset={circumference * (1 - ratio)}
        />
      </svg>
      <div className="ds-gauge-label"><strong>{value}</strong><span>{max === 100 ? '%' : `of ${max}`}</span></div>
    </div>
    <h3>{label}</h3>
    {caption && <p>{caption}</p>}
  </article>;
}

export function ProgressTrack({ value, tone = '' }) {
  return <div className={`ds-progress ${tone}`} role="progressbar" aria-valuenow={value} aria-valuemin="0" aria-valuemax="100">
    <span style={{ width: `${Math.max(0, Math.min(100, value))}%` }} />
  </div>;
}

export function PhoneFrame({ label, children, splash = false }) {
  return <div className="ds-phone">
    <div className="ds-phone-label">{label}</div>
    <div className="ds-phone-frame">
      <div className="ds-phone-notch" />
      <div className="ds-phone-screen">
        {splash ? children : <>
          <div className="ds-phone-status"><span>9:41</span><span>●●● ▰</span></div>
          {children}
        </>}
      </div>
    </div>
  </div>;
}

export function PhoneHeader({ title, subtitle }) {
  return <div className="ds-phone-header"><h3>{title}</h3><p>{subtitle}</p></div>;
}

export function AppMobileTabBar() {
  const items = [
    ['Home', '/dashboard'], ['Resource', '/materials'], ['Exams', '/exams'],
    ['Compete', '/competitions'], ['Analytics', '/analytics'], ['Wallet', '/bravos'],
  ];
  return <nav className="ds-mobile-tabbar" aria-label="Primary mobile navigation">
    {items.map(([label, to]) => <NavLink key={to} to={to} className={({ isActive }) => isActive ? 'active' : ''}>{label}</NavLink>)}
  </nav>;
}
