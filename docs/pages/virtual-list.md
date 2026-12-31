title: Virtual list
summary: Any number of rows. Only the ones in sight are built.
---
{{demo virtual_list 340}}


Rows are one height for all (`uniform`), a height for each (`heights`), or measured as they are built (`estimated`). Key each row with `zer0.Key.item`.

`Ui.scrollToIndex` goes to a row, wherever it is. With `follow_end`, a list that is at its end stays there as rows are added, as in a chat.

## Options

{{options VirtualListOptions}}

## In two directions

`virtualGrid` does the same for rows and columns, for a spreadsheet.

{{options VirtualGridOptions}}
