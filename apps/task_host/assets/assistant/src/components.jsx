// Renderers for the closed library. Plain elements and text only: React
// escapes every string, and no prop becomes a URL, HTML or style.
import { useRef } from "react";
import { emit, openSection, prefill } from "./actions.js";

const Button = ({ label, detail, className }) => {
  const ref = useRef(null);
  return (
    <button ref={ref} type="button" className={className} onClick={() => emit(ref.current, detail)}>
      {label}
    </button>
  );
};

export const renderers = {
  Reply: ({ props, renderNode }) => <div className="bk-reply">{renderNode(props.blocks)}</div>,
  Text: ({ props }) => <p className="bk-text">{props.text}</p>,
  Metric: ({ props }) => (
    <div className="bk-metric">
      <span>{props.label}</span>
      <strong>{props.value}</strong>
      {props.note ? <span className="bk-note">{props.note}</span> : null}
    </div>
  ),
  TaskTable: ({ props, renderNode }) => (
    <table className="bk-table">
      <caption>{props.title}</caption>
      <thead>
        <tr><th scope="col">Task</th><th scope="col">State</th><th scope="col">Due</th></tr>
      </thead>
      <tbody>{renderNode(props.rows)}</tbody>
    </table>
  ),
  TaskRow: ({ props }) => (
    <tr data-task={props.task_id}>
      <td>{props.title}</td>
      <td>{props.state}</td>
      <td>{props.due ?? "—"}</td>
    </tr>
  ),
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
