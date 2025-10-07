import re, os, glob
import pandas as pd
import plotly.express as px
import streamlit as st

# ======= Config =======
st.set_page_config(page_title="Oracle Segments – Multi-DB", layout="wide")

# CSS leve (tabelas mais compactas + cabeçalho sticky)
st.markdown("""
<style>
/* compactar dataframes */
[data-testid="stDataFrame"] div[role="table"] { font-size: 13px; }
.tbl th, .tbl td { border: 1px solid #eaeaea; padding: 6px; }
.tbl th { background: #f6f6f6; }
/* tabela sticky header */
.sticky thead tr th {
  position: sticky; top: 0; z-index: 1; background: #f6f6f6;
}
.kpi {
  padding: 14px; border-radius: 14px; border: 1px solid #eee; background: #fafafa;
}
</style>
""", unsafe_allow_html=True)

# ======= Sidebar: Inputs =======
with st.sidebar:
    st.header("⚙️ Filtros")
    pasta = st.text_input("📂 Pasta com CSVs", value=".")
    padrao = st.text_input("🔎 Padrão de arquivos", value="*.csv")
    only_tables = st.checkbox("Mostrar apenas TABELAS", value=False)
    pattern = st.text_input("OBJECT_NAME (LIKE) – ex: BKP, TESTE")
    top_n = st.slider("Top N objetos", 5, 300, 20, 5)
    st.caption("Dica: use vírgulas para múltiplos termos e curingas * e ?")

@st.cache_data(show_spinner=False)
def carregar_varios_csv(pasta, padrao):
    arquivos = glob.glob(os.path.join(pasta, padrao))
    if not arquivos:
        return pd.DataFrame(), []
    frames, nomes = [], []
    for path in arquivos:
        df = pd.read_csv(path)
        source = os.path.splitext(os.path.basename(path))[0]
        df["SOURCE_DB"] = source
        frames.append(df); nomes.append(source)
    full = pd.concat(frames, ignore_index=True)

    rename_map = {
        "owner":"OWNER", "object_name":"OBJECT_NAME", "object_type":"OBJECT_TYPE",
        "segment_type":"SEGMENT_TYPE", "tablespace_name":"TABLESPACE_NAME",
        "partition_name":"PARTITION_NAME", "size_gb":"SIZE_GB"
    }
    full.rename(columns=rename_map, inplace=True)

    for col in ["OWNER","OBJECT_NAME","OBJECT_TYPE","SEGMENT_TYPE","TABLESPACE_NAME","PARTITION_NAME","SOURCE_DB"]:
        if col in full.columns:
            full[col] = full[col].fillna("").astype(str)
    if "SIZE_GB" in full.columns:
        full["SIZE_GB"] = pd.to_numeric(full["SIZE_GB"], errors="coerce").fillna(0.0)

    return full, nomes

df, nomes = carregar_varios_csv(pasta, padrao)

if df.empty:
    st.warning("Nenhum CSV encontrado. Ajuste a pasta/padrão na barra lateral.")
    st.stop()

with st.sidebar:
    dbs = st.multiselect("Databases", sorted(df["SOURCE_DB"].unique()), default=sorted(df["SOURCE_DB"].unique()))
    owners = st.multiselect("Owners", sorted(df["OWNER"].unique()))

# ======= Filtragem =======
filtered = df.copy()
if dbs:
    filtered = filtered[filtered["SOURCE_DB"].isin(dbs)]
if owners:
    filtered = filtered[filtered["OWNER"].isin(owners)]
if pattern.strip():
    terms = [t.strip() for t in pattern.split(",") if t.strip()]
    regex = "|".join([re.escape(t).replace(r"\*", ".*").replace(r"\?", ".") for t in terms])
    filtered = filtered[filtered["OBJECT_NAME"].str.contains(regex, case=False, na=False, regex=True)]
if only_tables:
    mask_obj = filtered["OBJECT_TYPE"].str.upper().eq("TABLE")
    mask_seg = filtered["SEGMENT_TYPE"].str.upper().eq("TABLE")
    filtered = filtered[mask_obj | mask_seg]

# ======= KPIs =======
total_gb = filtered["SIZE_GB"].sum()
total_objs = filtered[["SOURCE_DB","OWNER","OBJECT_NAME"]].drop_duplicates().shape[0]
total_owners = filtered["OWNER"].nunique()
total_dbs = filtered["SOURCE_DB"].nunique()

k1, k2, k3, k4 = st.columns(4)
k1.markdown(f'<div class="kpi"><b>Total GB</b><br><span style="font-size:22px">{total_gb:,.2f}</span></div>', unsafe_allow_html=True)
k2.markdown(f'<div class="kpi"><b>Objetos</b><br><span style="font-size:22px">{total_objs:,}</span></div>', unsafe_allow_html=True)
k3.markdown(f'<div class="kpi"><b>Owners</b><br><span style="font-size:22px">{total_owners:,}</span></div>', unsafe_allow_html=True)
k4.markdown(f'<div class="kpi"><b>Databases</b><br><span style="font-size:22px">{total_dbs:,}</span></div>', unsafe_allow_html=True)

# ======= Abas =======
tab_overview, tab_objects, tab_summaries, tab_export = st.tabs(["📈 Overview", "📄 Objects", "🧾 Summaries", "📤 Export"])

with tab_overview:
    st.subheader("Consumo de Segmentos (GB) – por Objeto e DB")
    fig = px.bar(
        filtered,
        x="OBJECT_NAME",
        y="SIZE_GB",
        color="SOURCE_DB",
        barmode="group",
        hover_data=["OWNER","SEGMENT_TYPE","TABLESPACE_NAME","PARTITION_NAME"]
    )
    fig.update_layout(xaxis={"categoryorder": "total descending"}, margin=dict(l=10,r=10,t=10,b=10))
    st.plotly_chart(fig, use_container_width=True)

    c1, c2 = st.columns(2)
    with c1:
        st.caption("Participação por TABLESPACE (global)")
        tbs_pie = (filtered.groupby("TABLESPACE_NAME", as_index=False)["SIZE_GB"].sum())
        if not tbs_pie.empty:
            st.plotly_chart(px.pie(tbs_pie, names="TABLESPACE_NAME", values="SIZE_GB", hole=0.35), use_container_width=True)
    with c2:
        st.caption("Participação por DB (global)")
        db_pie = (filtered.groupby("SOURCE_DB", as_index=False)["SIZE_GB"].sum())
        if not db_pie.empty:
            st.plotly_chart(px.pie(db_pie, names="SOURCE_DB", values="SIZE_GB", hole=0.35), use_container_width=True)
        # ===== Novo gráfico 1: Barras empilhadas por OWNER x SEGMENT_TYPE =====
    st.subheader("Composição por OWNER × SEGMENT_TYPE (GB)")
    owner_stack_df = (filtered.groupby(["OWNER", "SEGMENT_TYPE"], as_index=False)["SIZE_GB"]
                      .sum()
                      .sort_values("SIZE_GB", ascending=False))

    fig_owner_stack = px.bar(
        owner_stack_df,
        x="OWNER",
        y="SIZE_GB",
        color="SEGMENT_TYPE",
        barmode="stack",
        title=None,
        hover_data={"OWNER": True, "SEGMENT_TYPE": True, "SIZE_GB": ":.2f"}
    )
    fig_owner_stack.update_layout(
        xaxis={"categoryorder": "total descending"},
        margin=dict(l=10, r=10, t=10, b=10),
        legend_title_text="SEGMENT_TYPE"
    )
    st.plotly_chart(fig_owner_stack, use_container_width=True)

    # ===== Novo gráfico 2: Treemap DB → TABLESPACE → OBJECT_NAME =====
    st.subheader("Treemap por Database → Tablespace → Objeto (GB)")
    # Para evitar rótulos vazios
    treemap_df = filtered.copy()
    treemap_df["TABLESPACE_NAME"] = treemap_df["TABLESPACE_NAME"].replace("", "(sem tablespace)")
    treemap_df["OBJECT_NAME"] = treemap_df["OBJECT_NAME"].replace("", "(sem nome)")

    fig_tree = px.treemap(
        treemap_df,
        path=["SOURCE_DB", "TABLESPACE_NAME", "OBJECT_NAME"],
        values="SIZE_GB",
        color="SOURCE_DB",
        hover_data={"SIZE_GB": ":.2f"}
    )
    fig_tree.update_traces(root_color="lightgray")
    fig_tree.update_layout(margin=dict(l=10, r=10, t=10, b=10))
    st.plotly_chart(fig_tree, use_container_width=True)


with tab_objects:
    st.subheader("Objetos filtrados (detalhado)")
    def agg_unique(series: pd.Series) -> str:
        vals = [v for v in series.tolist() if v]
        return ", ".join(sorted(set(vals))) if vals else ""

    list_df = (filtered
               .groupby(["SOURCE_DB","OWNER","OBJECT_NAME"], as_index=False)
               .agg(TOTAL_SIZE_GB=("SIZE_GB","sum"),
                    TABLESPACES=("TABLESPACE_NAME", agg_unique),
                    SEGMENT_TYPES=("SEGMENT_TYPE", agg_unique))
               .sort_values(["TOTAL_SIZE_GB"], ascending=False))

    st.dataframe(
        list_df,
        use_container_width=True,
        hide_index=True,
        column_config={
            "TOTAL_SIZE_GB": st.column_config.NumberColumn("TOTAL_SIZE_GB (GB)", format="%.2f"),
        }
    )

    st.download_button("⬇️ CSV – Objetos filtrados", data=list_df.to_csv(index=False).encode("utf-8"),
                       file_name="objetos_filtrados_multi_db.csv", mime="text/csv")

    st.subheader(f"Top {top_n} objetos por tamanho (global)")
    top_df = list_df.head(top_n).reset_index(drop=True)
    st.dataframe(top_df, use_container_width=True, hide_index=True,
                 column_config={"TOTAL_SIZE_GB": st.column_config.NumberColumn("TOTAL_SIZE_GB (GB)", format="%.2f")})
    st.download_button(f"⬇️ CSV – Top {top_n}", data=top_df.to_csv(index=False).encode("utf-8"),
                       file_name=f"top_{top_n}_objetos.csv", mime="text/csv")

with tab_summaries:
    st.subheader("Resumo por DB + OWNER")
    owner_summary = (filtered.groupby(["SOURCE_DB","OWNER"], as_index=False)["SIZE_GB"]
                     .sum().rename(columns={"SIZE_GB":"TOTAL_SIZE_GB"})
                     .sort_values(["SOURCE_DB","TOTAL_SIZE_GB"], ascending=[True, False]))
    st.dataframe(owner_summary, use_container_width=True, hide_index=True,
                 column_config={"TOTAL_SIZE_GB": st.column_config.NumberColumn("TOTAL_SIZE_GB (GB)", format="%.2f")})
    st.download_button("⬇️ CSV – DB+OWNER", data=owner_summary.to_csv(index=False).encode("utf-8"),
                       file_name="resumo_db_owner.csv", mime="text/csv")

    st.subheader("Resumo por DB + SEGMENT_TYPE")
    seg_summary = (filtered.groupby(["SOURCE_DB","SEGMENT_TYPE"], as_index=False)["SIZE_GB"]
                   .sum().rename(columns={"SIZE_GB":"TOTAL_SIZE_GB"})
                   .sort_values(["SOURCE_DB","TOTAL_SIZE_GB"], ascending=[True, False]))
    st.dataframe(seg_summary, use_container_width=True, hide_index=True,
                 column_config={"TOTAL_SIZE_GB": st.column_config.NumberColumn("TOTAL_SIZE_GB (GB)", format="%.2f")})
    st.download_button("⬇️ CSV – DB+SEGMENT_TYPE", data=seg_summary.to_csv(index=False).encode("utf-8"),
                       file_name="resumo_db_segment_type.csv", mime="text/csv")

    st.subheader("Resumo por DB + TABLESPACE")
    tbs_summary = (filtered.groupby(["SOURCE_DB","TABLESPACE_NAME"], as_index=False)["SIZE_GB"]
                   .sum().rename(columns={"SIZE_GB":"TOTAL_SIZE_GB"})
                   .sort_values(["SOURCE_DB","TOTAL_SIZE_GB"], ascending=[True, False]))
    st.dataframe(tbs_summary, use_container_width=True, hide_index=True,
                 column_config={"TOTAL_SIZE_GB": st.column_config.NumberColumn("TOTAL_SIZE_GB (GB)", format="%.2f")})
    st.download_button("⬇️ CSV – DB+TABLESPACE", data=tbs_summary.to_csv(index=False).encode("utf-8"),
                       file_name="resumo_db_tablespace.csv", mime="text/csv")

with tab_export:
    st.subheader("Gerar Relatório (HTML / PDF)")
    def df_to_html(title: str, df_: pd.DataFrame) -> str:
        return f"<h2>{title}</h2>{df_.to_html(index=False, border=0, classes='tbl sticky')}"

    html_style = f"""
    <html><head><meta charset="utf-8">
    <style>
    body {{ font-family: Arial, sans-serif; margin: 24px; }}
    h1 {{ margin-bottom: 4px; }}
    h2 {{ margin-top: 28px; }}
    .tbl {{ border-collapse: collapse; width: 100%; font-size: 12px; }}
    .tbl th, .tbl td {{ border: 1px solid #eaeaea; padding: 6px; }}
    .tbl th {{ background: #f6f6f6; }}
    </style></head><body>
    <h1>Oracle Segments Report – Multi DB</h1>
    <div><b>Total de Consumo (GB):</b> {total_gb:,.2f}</div>
    """

    html_body = (
        df_to_html("Objetos filtrados (detalhado)", list_df) +
        df_to_html(f"Top {top_n} objetos", top_df) +
        df_to_html("Resumo por DB + OWNER", owner_summary) +
        df_to_html("Resumo por DB + SEGMENT_TYPE", seg_summary) +
        df_to_html("Resumo por DB + TABLESPACE", tbs_summary)
    )

    full_html = html_style + html_body + "</body></html>"

    st.download_button("⬇️ HTML – Relatório", data=full_html.encode("utf-8"),
                       file_name="oracle_segments_report.html", mime="text/html")

    gen_pdf = st.checkbox("Gerar PDF (requer pdfkit + wkhtmltopdf)", value=False)
    if gen_pdf:
        try:
            import pdfkit
            pdf_bytes = pdfkit.from_string(full_html, False)
            st.download_button("⬇️ PDF – Relatório", data=pdf_bytes,
                               file_name="oracle_segments_report.pdf", mime="application/pdf")
            st.success("PDF gerado com sucesso ✅")
        except Exception as e:
            st.warning(
                "Instale dependências para PDF:\n"
                "  pip install pdfkit\n"
                "  wkhtmltopdf (adicione ao PATH)\n\n"
                f"Erro: {e}"
            )
