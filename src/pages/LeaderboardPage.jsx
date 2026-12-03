import { useEffect, useMemo, useState } from 'react';
import { Activity, Crown, Medal, Trophy } from 'lucide-react';
import { SectionHeading } from '../components/DesignSystem.jsx';
import { useAuth } from '../context/AuthContext.jsx';
import { supabase } from '../lib/supabase.js';

const previewCompetitions = [
  { id: 'preview-arena', title: 'Weekly Arena · Preview', academic_level: 'all', stream: 'all' },
];

const previewRows = [
  { rank: 1, student_name: 'Selam Tesfaye', final_score: 96, is_winner: true, reward_amount_etb: 500 },
  { rank: 2, student_name: 'Mekdes Ali', final_score: 91, is_winner: true, reward_amount_etb: 300 },
  { rank: 3, student_name: 'Daniel Kassa', final_score: 87, is_winner: false, reward_amount_etb: 0 },
  { rank: 4, student_name: 'Ruth Samuel', final_score: 82, is_winner: false, reward_amount_etb: 0 },
];

export default function LeaderboardPage() {
  const { account } = useAuth();
  const [competitions, setCompetitions] = useState([]);
  const [selectedId, setSelectedId] = useState('');
  const [rows, setRows] = useState([]);
  const [loading, setLoading] = useState(true);
  const [loadingBoard, setLoadingBoard] = useState(false);
  const [error, setError] = useState('');
  const [source, setSource] = useState('live');

  const category = account?.profile?.academic_level || '';
  const stream = account?.profile?.stream || '';

  useEffect(() => {
    let mounted = true;

    async function loadCompetitions() {
      if (!supabase) {
        if (mounted) {
          setCompetitions(previewCompetitions);
          setSelectedId(previewCompetitions[0].id);
          setRows(previewRows);
          setSource('preview');
          setLoading(false);
        }
        return;
      }

      const { data, error: loadError } = await supabase
        .from('competitions')
        .select('id,title,academic_level,stream,status,ends_at')
        .not('status', 'in', '(draft,cancelled)')
        .order('created_at', { ascending: false })
        .limit(100);

      if (!mounted) return;

      if (loadError || !data?.length) {
        setCompetitions(previewCompetitions);
        setSelectedId(previewCompetitions[0].id);
        setRows(previewRows);
        setSource('preview');
        setError(loadError?.message || '');
      } else {
        const eligible = data.filter((competition) => (
          (!category || !competition.academic_level || competition.academic_level === category)
          && (!stream || !competition.stream || competition.stream === stream)
        ));
        const available = eligible.length ? eligible : data;
        setCompetitions(available);
        setSelectedId(available[0].id);
        setError('');
      }

      setLoading(false);
    }

    loadCompetitions();
    return () => { mounted = false; };
  }, [category, stream]);

  useEffect(() => {
    let mounted = true;

    async function loadBoard() {
      if (!selectedId) return;
      if (selectedId.startsWith('preview-')) {
        setRows(previewRows);
        setSource('preview');
        return;
      }

      setLoadingBoard(true);
      setSource('live');

      const { data, error: boardError } = await supabase.rpc('get_competition_leaderboard', {
        p_competition_id: selectedId,
      });

      if (!boardError && Array.isArray(data) && data.length) {
        if (mounted) setRows(data);
      } else {
        const { data: resultRows, error: resultError } = await supabase
          .from('competition_results')
          .select('user_id,final_score,is_winner,reward_amount_etb')
          .eq('competition_id', selectedId)
          .order('final_score', { ascending: false })
          .limit(100);

        if (mounted) {
          if (!resultError && resultRows?.length) {
            setRows(resultRows.map((row, index) => ({
              rank: index + 1,
              student_name: 'Learner',
              final_score: row.final_score,
              is_winner: row.is_winner,
              reward_amount_etb: row.reward_amount_etb,
            })));
          } else {
            setRows([]);
            setSource('preview');
          }
        }
      }

      if (mounted) setLoadingBoard(false);
    }

    loadBoard();
    return () => { mounted = false; };
  }, [selectedId]);

  const selectedCompetition = useMemo(
    () => competitions.find((competition) => competition.id === selectedId),
    [competitions, selectedId],
  );

  return <section className="ds-page" aria-label="Leaderboard">
    <SectionHeading
      eyebrow="COMPETITION LEADERBOARD"
      title="Standings in your category"
      description="Only competitions registered for your academic level are shown here."
      action={<span className={`ds-source-chip${source === 'preview' ? ' preview' : ''}`}>
        {source === 'preview' ? 'Preview standings' : 'Live standings'}
      </span>}
    />

    {error && <div className="competition-empty"><Activity size={22} /><h3>Live standings unavailable</h3><p>{error} Showing a preview instead.</p></div>}

    {loading ? (
      <div className="competition-empty"><span className="loading-inline" /> Loading competitions…</div>
    ) : (
      <>
        <article className="ds-card">
          <div className="ds-card-header">
            <div>
              <h3 className="ds-card-title">Select competition</h3>
              <p className="ds-card-subtitle">{category || 'Your category'} · {stream || 'All streams'}</p>
            </div>
            <Trophy size={18} />
          </div>
          <div className="leaderboard-competition-list">
            {competitions.map((competition) => <button
              type="button"
              key={competition.id}
              className={`leaderboard-competition${competition.id === selectedId ? ' active' : ''}`}
              onClick={() => setSelectedId(competition.id)}
            >
              <strong>{competition.title}</strong>
              <small>{competition.academic_level === 'all' ? 'All levels' : competition.academic_level || 'All levels'}</small>
            </button>)}
          </div>
        </article>

        <article className="ds-card">
          <div className="ds-card-header">
            <div>
              <h3 className="ds-card-title">{selectedCompetition?.title || 'Leaderboard'}</h3>
              <p className="ds-card-subtitle">Ranked by final examination score.</p>
            </div>
            <Medal size={18} />
          </div>

          {loadingBoard ? (
            <div className="competition-empty"><span className="loading-inline" /> Loading standings…</div>
          ) : rows.length ? (
            <div className="admin-table-wrap">
              <table className="admin-table leaderboard-table">
                <thead><tr><th>Rank</th><th>Learner</th><th>Final score</th><th>Standing</th><th>Reward</th></tr></thead>
                <tbody>
                  {rows.map((row, index) => <tr key={`${row.user_id || row.student_name}-${index}`}>
                    <td><strong className="leaderboard-rank">#{row.rank ?? index + 1}</strong></td>
                    <td><strong>{row.student_name || 'Learner'}</strong></td>
                    <td>{Number(row.final_score || 0).toFixed(1)}%</td>
                    <td>{row.rank === 1 || row.is_winner ? <span className="status-pill status-active"><Crown size={12} /> Winner</span> : 'Ranked'}</td>
                    <td>{Number(row.reward_amount_etb || 0).toLocaleString()} ETB</td>
                  </tr>)}
                </tbody>
              </table>
            </div>
          ) : (
            <div className="competition-empty"><Trophy size={22} /><h3>No finalized results yet</h3><p>Standings appear after competition results are finalized.</p></div>
          )}
        </article>
      </>
    )}
  </section>;
}
