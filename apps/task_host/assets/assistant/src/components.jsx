// Renderers for the closed library. Plain elements and text only: React
// escapes every string, and no prop becomes a URL, HTML or style. A number
// with tasks, and every task row, expands on click.
import { useRef, useState } from "react";
import { ask, emit, focusTask, openSection, prefill } from "./actions.js";

const Button = ({ label, detail, className }) => {
  const ref = useRef(null);
  return (
    <button ref={ref} type="button" className={className} onClick={() => emit(ref.current, detail)}>
      {label}
    </button>
  );
};

const Rows = ({ rows, renderNode }) => (
  <table className="bk-table">
    <thead>
      <tr><th scope="col">Task</th><th scope="col">State</th><th scope="col">Due</th></tr>
    </thead>
    <tbody>{renderNode(rows)}</tbody>
  </table>
);

const Metric = ({ props, renderNode }) => {
  const [open, setOpen] = useState(false);
  const tasks = props.tasks ?? [];
  const body = (
    <>
      <span>{props.label}</span>
      <strong>{props.value}</strong>
      {props.note ? <span className="bk-note">{props.note}</span> : null}
    </>
  );
  if (!tasks.length) return <div className="bk-metric">{body}</div>;
  return (
    <div className="bk-metric bk-expandable">
      <button type="button" className="bk-metric-toggle" aria-expanded={open} onClick={() => setOpen(!open)}>
        {body}
        <span className="bk-more">{open ? "Hide tasks" : `Show ${tasks.length} task${tasks.length === 1 ? "" : "s"}`}</span>
      </button>
      {open ? <Rows rows={tasks} renderNode={renderNode} /> : null}
    </div>
  );
};

const TaskRow = ({ props }) => {
  const [open, setOpen] = useState(false);
  const ref = useRef(null);
  return (
    <>
      <tr data-task={props.task_id} className="bk-row">
        <td>
          <button type="button" className="bk-row-toggle" aria-expanded={open} onClick={() => setOpen(!open)}>
            {props.title}
          </button>
        </td>
        <td>{props.state}</td>
        <td>{props.due ?? "—"}</td>
      </tr>
      {open ? (
        <tr className="bk-row-detail">
          <td colSpan={3} ref={ref}>
            <span className="bk-note">{props.task_id}</span>
            <button type="button" className="bk-open" onClick={() => emit(ref.current, focusTask(props.task_id))}>
              Show on page
            </button>
            <button
              type="button"
              className="bk-open"
              onClick={() => ask(ref.current, `Tell me more about task ${props.task_id} (“${props.title}”): where it stands and what to do next.`)}
            >
              Ask about this
            </button>
          </td>
        </tr>
      ) : null}
    </>
  );
};

export const renderers = {
  Reply: ({ props, renderNode }) => <div className="bk-reply">{renderNode(props.blocks)}</div>,
  Text: ({ props }) => <p className="bk-text">{props.text}</p>,
  Metric,
  TaskTable: ({ props, renderNode }) => (
    <section className="bk-tasks">
      <h3 className="bk-caption">{props.title}</h3>
      <Rows rows={props.rows} renderNode={renderNode} />
    </section>
  ),
  TaskRow,
  References: ({ props, renderNode }) => (
    <section className="bk-references">
      <h3>{props.title}</h3>
      <ul>{renderNode(props.items)}</ul>
    </section>
  ),
  Reference: ({ props }) => (
    <li><strong>{props.title}</strong> <span>{props.detail}</span></li>
  ),
  OpenSection: ({ props }) => <Button className="bk-open" label={props.label} detail={openSection(props.section)} />,
  Prefill: ({ props }) => (
    <Button className="bk-prefill" label={`${props.label} — review and sign`} detail={prefill(props.task_id, props.action, props.text)} />
  ),
};
