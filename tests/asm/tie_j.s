# tie_j.s - (see tie.s) A jump at 0: GNU's first guess is c.j, which
# reaches (2046 bytes); so would jal (2048).

    j       1f
    .space  2044
1:  ret
